-- Pure state reducer for authoritative MC events. It performs no Unreal calls or file writes.
-- World.new({dimension='minecraft:overworld',player=mc_uuid?,on_upsert,on_remove,on_lifecycle})
-- :ingest(row), :tick(budget_ms,max_steps), :set_view(dim, player?), :get(dim,x,y,z), :fluid_at(dim,x,y,z), :status()
local World={};World.__index=World
local FULL={{0,0,0,1,1,1}}
local function finite(v)return type(v)=='number'and v==v and v~=math.huge and v~=-math.huge end
local function integer(v)return finite(v)and v==math.floor(v)end
local function copy(t)local r={};for k,v in pairs(t or{})do r[k]=v end;return r end
local function coordinate(at,n)
 if type(at)~='table'or #at~=n then return false end
 for i=1,n do if not integer(at[i])or math.abs(at[i])>30000000 then return false end end;return true
end
local function key(at)return('%d:%d:%d'):format(at[1],at[2],at[3])end
local function inside(at,b)return at[1]>=b[1]and at[2]>=b[2]and at[3]>=b[3]and at[1]<b[4]and at[2]<b[5]and at[3]<b[6]end
-- The reducer alone writes committed blocks. Keep an exact count and a small
-- column index; repeated END/status queries need not revisit the whole world.
local function column_id(at)return math.floor(at[1]/16)..':'..math.floor(at[3]/16)end
local function new_column(at)
 local x,z=math.floor(at[1]/16),math.floor(at[3]/16)
 return{id=x..':'..z,x=x,z=z,blocks={},keys={},seen={},count=0}
end
local function column_store(column,k,value)
 local previous=column.blocks[k]
 if value and not column.seen[k]then column.seen[k]=true;column.keys[#column.keys+1]=k end
 column.blocks[k]=value;column.count=column.count+(value and 1 or 0)-(previous and 1 or 0)
 return previous
end
local function register_column(world,id)
 if not world.column_seen[id]then world.column_seen[id]=true;world.column_keys[#world.column_keys+1]=id end
end
local function lookup(world,k)
 if type(k)~='string'then return end
 local x,_,z=k:match('^(-?%d+):(-?%d+):(-?%d+)$');if not x then return end
 local column=world.block_columns[math.floor(tonumber(x)/16)..':'..math.floor(tonumber(z)/16)]
 return column and column.blocks[k]
end
-- Frozen consumers read blocks through indexing/pairs. The column map is the
-- sole store: one non-yielding pointer publication commits an END's own columns.
local function block_view(world)
 return setmetatable({},{__index=function(_,k)return lookup(world,k)end,
  __newindex=function()error('Authoritative blocks are read-only')end,
  __pairs=function()
   local columns=world.block_columns;local ci,column,k
   return function()
    while true do
     if column then local value;k,value=next(column.blocks,k);if k then return k,value end end
     ci,column=next(columns,ci);k=nil;if not ci then return end
    end
   end
  end})
end
local function store(world,k,value)
 local previous=world.blocks[k];local at=value and value.at or previous and previous.at
 if not at then return end
 local id=column_id(at);local column=world.block_columns[id]
 if not column then column=new_column(at);world.block_columns[id]=column;register_column(world,id)end
 column_store(column,k,value);world.block_count=world.block_count+(value and 1 or 0)-(previous and 1 or 0)
 if column.count==0 then world.block_columns[id]=nil end
 return previous
end
local function column_intersects(column,b)
 local x,z=column.x*16,column.z*16
 return x<b[4]and x+16>b[1]and z<b[6]and z+16>b[3]
end
local function valid_bounds(b)
 if not coordinate(b,6)then return false end
 return b[1]<b[4]and b[2]<b[5]and b[3]<b[6]
end
local function valid_block(g)
 if type(g)~='table'or not coordinate(g.at,3)or(g.op~='upsert'and g.op~='remove')then return false end
 if type(g.id)~='string'or not g.id:match('^[%w_%.%-]+:[%w_/%.%-]+$')then return false end
 if type(g.boxes)~='table'or #g.boxes>256 then return false end
 for _,box in ipairs(g.boxes)do
  if type(box)~='table'or #box~=6 then return false end
  for i=1,6 do if not finite(box[i])or math.abs(box[i])>16 then return false end end
  if box[1]>=box[4]or box[2]>=box[5]or box[3]>=box[6]then return false end
 end
 if type(g.solid)~='boolean'or g.solid~=(#g.boxes>0)or type(g.visible)~='boolean'then return false end
 if type(g.fluid)~='table'or(g.fluid.kind~='none'and g.fluid.kind~='water'and g.fluid.kind~='lava'and g.fluid.kind~='other')then return false end
 if g.fluid.kind~='none'and(not finite(g.fluid.height)or g.fluid.height<0 or g.fluid.height>1)then return false end
 if g.snapshot~=nil and type(g.snapshot)~='string'then return false end
 return true
end
local function valid_event(e)
 if type(e)~='table'or type(e.op)~='string'then return false end
 if e.op=='snapshot_begin'or e.op=='snapshot_end'or e.op=='snapshot_cancel'then
  return type(e.snapshot)=='string'and coordinate(e.at,2)and valid_bounds(e.bounds)
 elseif e.op=='chunk_load'or e.op=='chunk_unload'then return coordinate(e.at,2)
 elseif e.op=='player_view'then return type(e.player)=='string'and type(e.to)=='string'and integer(e.view)
 end
 return true
end
function World.new(options)
 options=options or{}
 return setmetatable({options=options,dimension=options.dimension or'minecraft:overworld',player=options.player,
  worlds={},snapshots={},committed_snapshots={},committed_order={},retired={},session=nil,seq=0,last_gap_seq=0,generation=1,
  snapshot_jobs={},snapshot_head=1,snapshot_tail=0,clock=options.clock or os.clock,
  applied=0,duplicates=0,rejected=0,legacy=0,gaps=0,needs_resync=false},World)
end
function World:_world(dim)
 local w=self.worlds[dim]
 if not w then w={chunks={},metadata={},block_count=0,block_columns={},column_keys={},column_seen={}};w.blocks=block_view(w);self.worlds[dim]=w end
 return w
end
function World:_callback(name,value)
 local f=self.options[name];if f then return f(value)end
end
function World:_event(row,e)
 local event=copy(e);event.dim=row.dim;event.session=self.session;event.seq=row.seq;event.tick=row.tick
 event.schema=row.v;event.row_ops=#(row.ops or{});event.row_lifecycle=#(row.lifecycle or{})
 local f=self.options.on_lifecycle;if f then return f(event,row)end
end
function World:_remove(dim,k,no_mirror)
 local world=self:_world(dim);local previous=world.blocks[k]
 if not previous then return end;store(world,k,nil)
 if dim==self.dimension then local g=copy(previous);g.op='remove';self:_callback('on_remove',g)end
 if not no_mirror then self:_mirror_delta(dim,k,previous,nil)end
end
function World:_put(dim,g)
 local value=copy(g);value.dim=dim;value.session=self.session;value.revision=self.seq
 local world=self:_world(dim);local k=key(value.at)
 local previous=world.blocks[k]
 if g.op=='remove'then self:_remove(dim,k,true);value=nil
 else store(world,k,value);if dim==self.dimension then self:_callback('on_upsert',value)end end
 self:_mirror_delta(dim,k,previous,value,g.at)
end
function World:set_view(dim,player,view)
 assert(type(dim)=='string','dimension key required')
 if player~=nil then self.player=player end
 if view~=nil then self.view=view elseif self.pending_view and self.pending_view.to==dim then self.view=self.pending_view.view end
 if self.pending_view and self.pending_view.to==dim then self.pending_view=nil end
 if dim==self.dimension then return end
 local old=self.worlds[self.dimension]
 if old then for _,g in pairs(old.blocks)do local removed=copy(g);removed.op='remove';self:_callback('on_remove',removed)end end
 self.dimension=dim;local current=self.worlds[dim]
 if current then for _,g in pairs(current.blocks)do self:_callback('on_upsert',g)end end
end
function World:_clear_dimension(dim)
 local world=self.worlds[dim]
 if world then
  local keys={};for k in pairs(world.blocks)do keys[#keys+1]=k end
  for _,k in ipairs(keys)do self:_remove(dim,k)end
 end
 self.worlds[dim]=nil
 for id,stage in pairs(self.snapshots)do if stage.dim==dim then self.snapshots[id]=nil end end
 for id,receipt in pairs(self.committed_snapshots)do if receipt.dim==dim then self.committed_snapshots[id]=nil end end
end
function World:_reset(session)
 if self.session then self.retired[self.session]=true end
 local dimensions={};for dim in pairs(self.worlds)do dimensions[#dimensions+1]=dim end
 for _,dim in ipairs(dimensions)do self:_clear_dimension(dim)end
 self.worlds={};self.snapshots={};self.committed_snapshots={};self.committed_order={};self.session=session;self.seq=0;self.last_gap_seq=0;self.needs_resync=true
 self.generation=self.generation+1;self.snapshot_jobs={};self.snapshot_head=1;self.snapshot_tail=0
 self:_callback('on_lifecycle',{op='session_reset',session=session,dim=self.dimension,resync_required=true})
end
function World:_touch(dim,g)
 for _,stage in pairs(self.snapshots)do
  if stage.dim==dim and inside(g.at,stage.bounds)then
   local k=key(g.at);if not stage.touched[k]then
    stage.touched[k]=true;stage.newer_deltas=stage.newer_deltas+1
    if stage.actions and not stage.swapped and stage.actions[k]then
     local kind=stage.actions[k];stage[kind..'_count']=stage[kind..'_count']-1;stage.actions[k]=nil
    end
   end
  end
 end
end
-- END jobs own private columns until their single logical publication. Stable
-- column/cell key cursors survive concurrent removes and additions; ordinary
-- deltas mirror into the private map and always outrank a snapshot body.
function World:_private_column(stage,id,at)
 local column=stage.private_columns[id];if column then return column end
 local world=stage.world;local base=world.block_columns[id]
 column=new_column(at or{base.x*16,0,base.z*16});stage.private_columns[id]=column
 stage.next_columns[id]=nil;register_column(world,id)
 if not stage.columns_seen[id]then stage.columns_seen[id]=true end
 if base then stage.copy_columns[#stage.copy_columns+1]={base=base,column=column,index=1}end
 return column
end
function World:_private_store(stage,column,k,value)
 local previous=column_store(column,k,value)
 stage.next_columns[column.id]=column.count>0 and column or nil
 stage.stored=stage.stored+(value and inside(value.at,stage.bounds)and 1 or 0)
  -(previous and inside(previous.at,stage.bounds)and 1 or 0)
end
function World:_mirror_delta(dim,k,previous,value,at)
 at=value and value.at or previous and previous.at or at;if not at then return end
 local world=self.worlds[dim];local id=column_id(at)
 for _,stage in pairs(self.snapshots)do if stage.dim==dim and stage.next_columns and not stage.swapped then
  local column=stage.private_columns[id]
  local current_column=world.block_columns[id]or new_column(at)
  if column_intersects(current_column,stage.bounds)then
   column=column or self:_private_column(stage,id,at)
   self:_private_store(stage,column,k,value)
  elseif column then self:_private_store(stage,column,k,value)end
 end end
end
function World:_snapshot_end(row,e)
 local stage=self.snapshots[e.snapshot];if not stage or stage.ending then return end
 stage.ending=true;stage.end_seq=row.seq;stage.end_row=row;stage.end_event=e
 self.snapshot_tail=self.snapshot_tail+1;self.snapshot_jobs[self.snapshot_tail]=stage
end
function World:_snapshot_unit(stage)
 if not stage.phase then
  stage.world=self:_world(stage.dim);stage.phase='columns';stage.column_index=1
  local b=stage.bounds
  stage.column_x=math.floor(b[1]/16);stage.column_z=math.floor(b[3]/16)
  stage.columns_x=math.floor((b[4]-1)/16)-stage.column_x+1
  stage.columns_z=math.floor((b[6]-1)/16)-stage.column_z+1
  -- Real per-column ENDs take one direct lookup. A huge sparse bounds input
  -- keeps the original occupied-key cursor instead of walking empty space.
  local known=#stage.world.column_keys
  stage.direct_columns=stage.columns_x<=known and stage.columns_z<=known/stage.columns_x
  stage.next_columns={};stage.private_columns={};stage.columns_seen={};stage.copy_columns={};stage.copy_index=1
  stage.stored=0;stage.removals={};stage.upserts={};stage.actions={};stage.upsert_count=0;stage.removal_count=0;stage.clear_column=1;stage.clear_index=1;stage.body_index=1
 end
 local world=stage.world
 -- New columns introduced by a later delta also join this bounded copy queue.
 local copying=stage.copy_columns[stage.copy_index]
 if copying and stage.phase~='callbacks_remove'and stage.phase~='callbacks_upsert'and not stage.swapped then
  local k=copying.base.keys[copying.index]
  if k then
   copying.index=copying.index+1
   local current=world.blocks[k]
   if current then self:_private_store(stage,copying.column,k,current)end
  else stage.copy_index=stage.copy_index+1 end
  return
 end
 if stage.phase=='columns'then
  local index=stage.column_index-1;local id
  if stage.direct_columns then
   if index<stage.columns_x*stage.columns_z then
    id=(stage.column_x+index%stage.columns_x)..':'..(stage.column_z+index//stage.columns_x)
   end
  else id=world.column_keys[stage.column_index]end
  if id then
   stage.column_index=stage.column_index+1;local column=world.block_columns[id]
   if column and not stage.columns_seen[id]and column_intersects(column,stage.bounds)then
    self:_private_column(stage,id)
   end
  else stage.phase='clear' end
 elseif stage.phase=='clear'then
  local item=stage.copy_columns[stage.clear_column]
  if not item then stage.phase='body'
  else
   local k=item.base.keys[stage.clear_index]
   if not k then stage.clear_column=stage.clear_column+1;stage.clear_index=1
   else
    stage.clear_index=stage.clear_index+1;local previous=item.column.blocks[k]
    local body=stage.blocks[k]
    if stage.replace and previous and inside(previous.at,stage.bounds)and not stage.touched[k]and(not body or body.op=='remove')then
     self:_private_store(stage,item.column,k,nil)
     local removed=copy(previous);removed.op='remove';stage.removals[#stage.removals+1]=removed
     stage.actions[k]='removal';stage.removal_count=stage.removal_count+1
    end
   end
  end
 elseif stage.phase=='body'then
  local k=stage.block_keys[stage.body_index]
  if not k then stage.phase='swap'
  else
   stage.body_index=stage.body_index+1;local g=stage.blocks[k]
   if g and not stage.touched[k]then
    local column=self:_private_column(stage,column_id(g.at),g.at)
    if g.op=='remove'then
     local previous=column.blocks[k]
     if previous then
      self:_private_store(stage,column,k,nil);local removed=copy(previous);removed.op='remove'
      stage.removals[#stage.removals+1]=removed;stage.actions[k]='removal';stage.removal_count=stage.removal_count+1
     end
    else
     local value=copy(g);value.dim=stage.dim;value.session=stage.session;value.revision=stage.end_seq
     self:_private_store(stage,column,k,value);stage.upserts[#stage.upserts+1]=value;stage.actions[k]='upsert';stage.upsert_count=stage.upsert_count+1
    end
   end
  end
 elseif stage.phase=='swap'then
  -- Only affected columns have private copies. Unrelated columns (including
  -- later deltas/new columns) remain in the actual store. No callback, yield,
  -- native call or row ingestion can interleave this whole END publication.
  local total=world.block_count
  for id,column in pairs(stage.private_columns)do
   local previous=world.block_columns[id];local next_column=stage.next_columns[id]
   total=total-(previous and previous.count or 0)+(next_column and next_column.count or 0)
   world.block_columns[id]=next_column
  end
  world.block_count=total;stage.swapped=true
  stage.receipt={snapshot=stage.id,session=stage.session,generation=stage.generation,dim=stage.dim,player=stage.player,at=stage.at,bounds=stage.bounds,
   begin_seq=stage.begin_seq,end_seq=stage.end_seq,upserts=stage.upsert_count,removals=stage.removal_count,
   newer_deltas=stage.newer_deltas,blocks=stage.stored,committed=true}
  stage.phase='callbacks_remove';stage.callback_index=1
 elseif stage.phase=='callbacks_remove'then
  local g=stage.removals[stage.callback_index]
  if not g then stage.phase='callbacks_upsert';stage.callback_index=1
  else
   stage.callback_index=stage.callback_index+1
   -- A delayed remove must not erase a newer canonical value or delta callback.
   if stage.dim==self.dimension and not stage.touched[key(g.at)]and world.blocks[key(g.at)]==nil then self:_callback('on_remove',g)end
  end
 elseif stage.phase=='callbacks_upsert'then
  local g=stage.upserts[stage.callback_index]
  if g then
   stage.callback_index=stage.callback_index+1
   if stage.dim==self.dimension and not stage.touched[key(g.at)]and world.blocks[key(g.at)]==g and g.revision==stage.end_seq then self:_callback('on_upsert',g)end
  else
   local receipt=stage.receipt
   self.snapshots[stage.id]=nil;self.committed_snapshots[stage.id]=receipt;self.committed_order[#self.committed_order+1]=stage.id
   while #self.committed_order>256 do self.committed_snapshots[table.remove(self.committed_order,1)]=nil end
   if stage.end_seq>=self.last_gap_seq then self.needs_resync=false end
   local finished=copy(stage.end_event);finished.committed=true;finished.commit=receipt
   self:_event(stage.end_row,finished);return true
  end
 end
end
function World:tick(budget_ms,max_steps)
 budget_ms=budget_ms or self.options.frame_budget_ms or 2;max_steps=max_steps or self.options.frame_steps or 128
 assert(budget_ms>=0 and max_steps>=0,'Nonnegative frame budget')
 local start=self.clock();local deadline=start+budget_ms/1000;local steps=0
 while steps<max_steps and self.snapshot_head<=self.snapshot_tail and self.clock()<deadline do
  local stage=self.snapshot_jobs[self.snapshot_head];local finished
  if self.snapshots[stage.id]~=stage or stage.session~=self.session or stage.generation~=self.generation
   or(stage.world and self.worlds[stage.dim]~=stage.world)or stage.end_seq<self.last_gap_seq then
   -- A real later gap makes this END obsolete, including unfinished callbacks
   -- after its logical swap. Retain the current map but publish no old receipt.
   if self.snapshots[stage.id]==stage then self.snapshots[stage.id]=nil end
   finished=true
  else
   for _=1,(self.options.snapshot_cells_per_step or 32)do
    if self.clock()>=deadline then break end
    finished=self:_snapshot_unit(stage);if finished then break end
   end
  end
  if finished then self.snapshot_jobs[self.snapshot_head]=nil;self.snapshot_head=self.snapshot_head+1 end
  steps=steps+1
 end
 if self.snapshot_head>self.snapshot_tail then self.snapshot_jobs={};self.snapshot_head=1;self.snapshot_tail=0 end
 return{steps=steps,elapsed_ms=(self.clock()-start)*1000,pending=self.snapshot_tail-self.snapshot_head+1}
end
function World:_lifecycle(row,e)
 local world=self:_world(row.dim)
 if e.op=='snapshot_begin'then
  self.snapshots[e.snapshot]={id=e.snapshot,dim=row.dim,bounds=e.bounds,at=e.at,player=e.player,begin_seq=row.seq,session=self.session,generation=self.generation,
   replace=e.replace~=false,blocks={},block_keys={},block_seen={},touched={},newer_deltas=0}
 elseif e.op=='snapshot_cancel'then
  local stage=self.snapshots[e.snapshot]
  -- Cancellation linearizes before the map swap. A completed logical swap must
  -- finish its callbacks, just as an END already committed by the old reducer.
  if not stage or not stage.swapped then self.snapshots[e.snapshot]=nil end
 elseif e.op=='snapshot_end'then
  self:_snapshot_end(row,e);return
 elseif e.op=='chunk_load'then world.chunks[e.at[1]..':'..e.at[2]]=true
 elseif e.op=='chunk_unload'then
  local keys={};for k,g in pairs(world.blocks)do
   if math.floor(g.at[1]/16)==e.at[1]and math.floor(g.at[3]/16)==e.at[2]then keys[#keys+1]=k end
  end
  for _,k in ipairs(keys)do self:_remove(row.dim,k)end
  world.chunks[e.at[1]..':'..e.at[2]]=nil
  for id,stage in pairs(self.snapshots)do
   local b=stage.bounds
   if stage.dim==row.dim and b[1]<(e.at[1]+1)*16 and b[4]>e.at[1]*16 and b[3]<(e.at[2]+1)*16 and b[6]>e.at[2]*16 then self.snapshots[id]=nil end
  end
  for id,receipt in pairs(self.committed_snapshots)do
   if receipt.dim==row.dim and receipt.at[1]==e.at[1]and receipt.at[2]==e.at[2]then self.committed_snapshots[id]=nil end
  end
 elseif e.op=='world_load'then world.metadata=copy(e)
 elseif e.op=='world_unload'then self:_clear_dimension(row.dim)
 elseif e.op=='resync_required'then self.needs_resync=true
 elseif e.op=='player_view'and self.player and e.player==self.player then
  self.pending_view=copy(e)
  local proceed=self:_event(row,e)
  if self.options.auto_view~=false and proceed~=false then self:set_view(e.to)end
  return
 end
 self:_event(row,e)
end
function World:_reject(reason)
 self.rejected=self.rejected+1;self:_callback('on_error',{reason=reason,session=self.session,seq=self.seq})
 return false,reason
end
function World:_legacy(row)
 if self.session then self.duplicates=self.duplicates+1;return true,'legacy_after_v2' end
 local dimension=row.dim or'minecraft:overworld';local geometry={}
 for _,g in ipairs(row.geometry or{})do if not coordinate(g.at,3)then return self:_reject('legacy_geometry')end;geometry[key(g.at)]=g end
 for _,kind in ipairs({'clear','set'})do
  local values=row[kind]or{};if type(values)~='table'or #values%3~=0 then return self:_reject('legacy_coordinates')end
  for i=1,#values,3 do if not coordinate({values[i],values[i+1],values[i+2]},3)then return self:_reject('legacy_coordinates')end end
 end
 for _,kind in ipairs({'clear','set'})do for i=1,#(row[kind]or{}),3 do
  local values=row[kind];local at={values[i],values[i+1],values[i+2]};local original=geometry[key(at)]
  local g=copy(original);g.at=at;g.op=kind=='set'and'upsert'or'remove'
  g.id=g.id or'palcraft:legacy_unknown';g.boxes=g.boxes or FULL;g.solid=#g.boxes>0
  g.visible=kind=='set'and original~=nil;g.render_kind=g.visible and'block'or'none'
  g.fluid={kind='none',empty=true,collision='ignore',simulation='minecraft'}
  g.legacy=true;g.geometry_missing=original==nil
  self:_put(dimension,g)
 end end
 self.legacy=self.legacy+1;return true,'legacy'
end
function World:ingest(row)
 if type(row)~='table'or row.t~='blocks'then return false,'not_world_event' end
 if row.v==nil then return self:_legacy(row)end
 if row.v~=2 or type(row.session)~='string'or row.session==''or not integer(row.seq)or row.seq<1 or type(row.dim)~='string'then
  return self:_reject('envelope')
 end
 if self.retired[row.session]then self.duplicates=self.duplicates+1;return true,'retired_session' end
 if self.session==row.session and row.seq<=self.seq then self.duplicates=self.duplicates+1;return true,'duplicate' end
 if type(row.ops)~='table'or #row.ops>8192 or(row.lifecycle~=nil and type(row.lifecycle)~='table')then return self:_reject('batch')end
 for _,g in ipairs(row.ops)do if not valid_block(g)then return self:_reject('block_state')end end
 for _,e in ipairs(row.lifecycle or{})do if not valid_event(e)then return self:_reject('lifecycle')end end
 if self.session~=row.session then self:_reset(row.session)end
 if self.seq>0 and row.seq>self.seq+1 then
  self.gaps=self.gaps+1;self.needs_resync=true;self.last_gap_seq=row.seq
   -- Missing pre-BEGIN rows cannot contribute a partial replacement or END.
   -- Keep the already published world; only a new complete snapshot can resync.
   for id,stage in pairs(self.snapshots)do if not stage.swapped then self.snapshots[id]=nil end end
  self:_event(row,{op='sequence_gap',expected=self.seq+1,received=row.seq,resync_required=true})
 end
 self.seq=row.seq
 for _,e in ipairs(row.lifecycle or{})do self:_lifecycle(row,e)end
 for _,g in ipairs(row.ops)do
  if g.snapshot then
   local stage=self.snapshots[g.snapshot]
   if stage and not stage.ending and stage.dim==row.dim and inside(g.at,stage.bounds)then
    local k=key(g.at);if not stage.block_seen[k]then stage.block_seen[k]=true;stage.block_keys[#stage.block_keys+1]=k end
    stage.blocks[k]=g
   end
  else self:_touch(row.dim,g);self:_put(row.dim,g)end
 end
 self.applied=self.applied+1;return true,'applied'
end
function World:get(dim,x,y,z)
 local world=self.worlds[dim];return world and world.blocks[key({x,y,z})]or nil
end
function World:fluid_at(dim,x,y,z)
 local g=self:get(dim,math.floor(x),math.floor(y),math.floor(z));local f=g and g.fluid
 if not f or f.kind=='none'or y-g.at[2]>=(f.height or 0)then return nil end
 -- Waterlogged solids are excluded from the volume. The voxel boxes remain the collision authority.
 if f.waterlogged then for _,b in ipairs(g.boxes or{})do
  local lx,ly,lz=x-g.at[1],y-g.at[2],z-g.at[3]
  if lx>=b[1]and lx<b[4]and ly>=b[2]and ly<b[5]and lz>=b[3]and lz<b[6]then return nil end
 end end
 local result=copy(f);result.at=g.at;result.dim=dim;result.solid=g.solid
 result.collision='ignore';return result
end
function World:fluid_volumes(dim,bounds)
 assert(valid_bounds(bounds),'finite exclusive region bounds required')
 local result={};local world=self.worlds[dim]
 for _,g in pairs(world and world.blocks or{})do local fluid=g.fluid
  if fluid and fluid.kind~='none'and g.at[1]<bounds[4]and g.at[1]+1>bounds[1]and g.at[2]<bounds[5]
   and g.at[2]+fluid.height>bounds[2]and g.at[3]<bounds[6]and g.at[3]+1>bounds[3]then
   result[#result+1]={at=g.at,dim=dim,kind=fluid.kind,height=fluid.height,source=fluid.source,falling=fluid.falling,
    flow=fluid.flow,surface=fluid.surface,waterlogged=fluid.waterlogged,solid_boxes=g.boxes,collision='ignore',simulation='minecraft'}
  end
 end
 return result
end
function World:committed_snapshot(id)return self.committed_snapshots[id]end
function World:region_status(dim,bounds,player)
 assert(valid_bounds(bounds),'finite exclusive region bounds required')
 local result={ready=false,dim=dim,bounds=bounds,session=self.session,seq=self.seq,reason='no_committed_snapshot',pending=0}
 for _,stage in pairs(self.snapshots)do
  local b=stage.bounds
  if stage.dim==dim and(not player or stage.player==player)and b[1]<bounds[4]and b[4]>bounds[1]
   and b[2]<bounds[5]and b[5]>bounds[2]and b[3]<bounds[6]and b[6]>bounds[3]then result.pending=result.pending+1 end
 end
 if result.pending>0 then result.reason='snapshot_in_progress';return result end
 for _,receipt in pairs(self.committed_snapshots)do local b=receipt.bounds
  if receipt.dim==dim and(not player or receipt.player==player)and receipt.session==self.session
   and receipt.end_seq>=self.last_gap_seq and b[1]<=bounds[1]and b[2]<=bounds[2]and b[3]<=bounds[3]
   and b[4]>=bounds[4]and b[5]>=bounds[5]and b[6]>=bounds[6]then
   result.ready=true;result.reason='committed_snapshot';result.proof=receipt;return result
  end
 end
 return result
end
function World:status()
 local dimensions={};local total=0;local active=0;local pending=0
 for dim,world in pairs(self.worlds)do local n=world.block_count
  dimensions[dim]=n;total=total+n;if dim==self.dimension then active=n end
 end
 for _ in pairs(self.snapshots)do pending=pending+1 end
 return {v=2,session=self.session,seq=self.seq,dimension=self.dimension,view=self.view,player=self.player,
  pending_view=self.pending_view,blocks=total,visible_view_blocks=active,dimensions=dimensions,snapshots=pending,applied=self.applied,
  duplicates=self.duplicates,rejected=self.rejected,legacy=self.legacy,gaps=self.gaps,needs_resync=self.needs_resync}
end
return World
