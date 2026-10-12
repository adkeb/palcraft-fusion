-- Real companion-to-chunk handoff. The existing companion owns the only journal
-- reader/reducer/timer. This module routes accepted rows and retires old handles
-- only after replacement native resources have committed on that same game thread.
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local G=dofile(dir..'chunk_geometry.lua')
local M={version=1};local Bridge={};Bridge.__index=Bridge
local function at_key(at)return('%d:%d:%d'):format(at[1],at[2],at[3])end
local function block_key(dim,at)return #dim..':'..dim..':'..at_key(at)end
local function inside(at,b)return at[1]>=b[1]and at[2]>=b[2]and at[3]>=b[3]and at[1]<b[4]and at[2]<b[5]and at[3]<b[6]end
local function intersects(a,b)return a[1]<b[4]and a[4]>b[1]and a[2]<b[5]and a[5]>b[2]and a[3]<b[6]and a[6]>b[3]end
local function clip(a,b)
 if not intersects(a,b)then return end
 return{math.max(a[1],b[1]),math.max(a[2],b[2]),math.max(a[3],b[3]),math.min(a[4],b[4]),math.min(a[5],b[5]),math.min(a[6],b[6])}
end
local function section_key(dim,at,size)
 return block_key(dim,{math.floor(at[1]/size)*size,math.floor(at[2]/size)*size,math.floor(at[3]/size)*size})
end
local function entry_at(k,e)
 if e.at then return e.at end
 local x,y,z=tostring(k):match('^(-?%d+):(-?%d+):(-?%d+)$')
 return x and{tonumber(x),tonumber(y),tonumber(z)}or nil
end
local function present(v)return v~=nil and v~=false and not G.is_null(v)end
local function sign_body(g)return type(g.id)=='string'and g.id:match('_sign$')~=nil end
local function same_origin(a,b)
 if not a or not b then return false end
 for _,k in ipairs({'X','Y','Z'})do if type(a[k])~='number'or type(b[k])~='number'or math.abs(a[k]-b[k])>1e-6 then return false end end
 return(a.y_origin or 64)==(b.y_origin or 64)
end
local function model_list(handles)
 local out={};for _,h in ipairs(handles.visual or{})do out[#out+1]=h end
 for _,h in ipairs(handles.special or{})do assert(h.kind=='dynamic'and h.native,'Non-model special requires explicit transaction adapter');out[#out+1]=h.native end
 return out
end
function M.new(o)
 assert(o and o.companion and o.views and o.geometry and o.models and o.json,'Companion/views/geometry/models/JSON required')
 local c=o.companion
 assert(c.world and type(c.world.ingest)=='function'and c.actors,'Existing authoritative companion reducer required')
 assert(type(c.install_consumer)=='function'and type(c.retire_legacy)=='function','Native companion handoff hooks required')
 assert(o.views.adapter and o.views.regions,'Existing per-ticket chunk_views facade required')
 assert(next(o.views.regions)==nil,'Install bridge before preparing region tickets')
 local self=setmetatable({options=o,companion=c,world=c.world,views=o.views,geometry=o.geometry,models=o.models,json=o.json,
  size=o.chunk_size or 16,installed=false,legacy_dimension=c.world.dimension or'minecraft:overworld',legacy_origin=G.clone(c.origin),
  bootstrap={},retirements={},scenes={},region_mappings={},block_events={},latest={},class_cache={},error=nil,
  stats={rows=0,legacy_suppressed=0,commits=0,retired_sections=0,retirement_retries=0,seeded_blocks=0}},Bridge)
 self.render_signature=assert(o.render_signature or c.render_signature,'Companion-owned render signature encoder required')
 self:_attach_adapter();self.world.clock=self.views.clock
 self.views.options.reader_row_pending=function()return self.companion.reader_row_pending or self.reader_row or self.companion.running==false or self.companion.error end
 -- Installed before any child is created; both normal END and late bootstrap
 -- consult the reducer's actual completed receipt with the original source seq.
 self.views.options.snapshot_world_generation=function()return self.world.generation end
 self.views.options.snapshot_coverage_valid=function(coverage)
  return coverage.session==self.world.session and coverage.world_generation==self.world.generation
   and coverage.seq>=(self.world.last_gap_seq or 0)
 end
 self.views.options.snapshot_commit_invalid=function(stage)
  if stage.session~=self.world.session then return'world_session_changed'end
  if stage.world_generation and stage.world_generation~=self.world.generation then return'world_generation_changed'end
  if stage.end_seq<(self.world.last_gap_seq or 0)then return'authoritative_sequence_gap'end
  local r=stage.reducer_receipt or self.world:committed_snapshot(stage.id)
  local pending=self.world.snapshots[stage.id]
  if r and r.committed==true and r.snapshot==stage.id and r.session==stage.session and r.generation==self.world.generation
   and r.dim==stage.dim and r.player==stage.player and r.end_seq==stage.end_seq
   and G.stable(r.bounds)==G.stable(stage.source_bounds or stage.bounds)then return end
  if pending and pending.session==stage.session and pending.generation==self.world.generation and pending.dim==stage.dim
   and pending.player==stage.player and pending.end_seq==stage.end_seq
   and G.stable(pending.bounds)==G.stable(stage.source_bounds or stage.bounds)then return end
  -- Normal END retains the actual World stage until completion, whose lifecycle
  -- pins the tiny receipt. Its absence here means cancel/unload/replacement, not
  -- a slow native commit or World's bounded completed-receipt cache rotation.
  return'authoritative_snapshot_cancelled_or_replaced'
 end
 self.views.options.snapshot_commit_ready=function(stage)
  if self.views.options.snapshot_commit_invalid(stage)then return false end
  local r=stage.reducer_receipt or self.world:committed_snapshot(stage.id)
  local ready=r and r.committed==true and r.snapshot==stage.id and r.session==stage.session and r.session==self.world.session
   and r.generation==self.world.generation and r.dim==stage.dim and r.player==stage.player and r.end_seq==stage.end_seq
   and r.end_seq>=(self.world.last_gap_seq or 0)and G.stable(r.bounds)==G.stable(stage.source_bounds or stage.bounds)
  if ready then stage.reducer_receipt=r end
  return ready
 end
 self.views.options.snapshot_cancel_accepted=function(stage)
  -- World publishes its columns before yielding delayed callbacks. A cancel in
  -- that interval cannot undo the accepted END; preserve the native plan while
  -- snapshot_commit_ready still waits for the actual completed receipt.
  local pending=self.world.snapshots[stage.id]
  return pending and pending.ending and pending.swapped==true and pending.session==stage.session
   and pending.session==self.world.session and pending.generation==self.world.generation
   and pending.dim==stage.dim and pending.player==stage.player and pending.end_seq==stage.end_seq
   and G.stable(pending.bounds)==G.stable(stage.source_bounds or stage.bounds)
 end
 local binding={version=2,bridge=self}
 binding.filter_legacy=function(kind,x,y,z,g)return self:filter_legacy(kind,{x,y,z},g)end
 binding.on_row=function(row,accepted,reason,checkpoint)return self:on_row(row,accepted,reason,checkpoint)end
 binding.on_lifecycle=function(event,row)
   if event.op=='sequence_gap'and event.session==self.world.session and event.seq==self.world.last_gap_seq then
    -- Retire old private plans through the original scheduler cancellation. Its
    -- current native sections remain owned; old BODY barriers cannot block resync.
    for _,region in pairs(self.views.regions)do
     local child=region.scheduler
     for _,stage in pairs(child.snapshots)do
      if stage.begin_seq and stage.begin_seq<event.seq then child:_cancel_snapshot(stage,'authoritative_sequence_gap')end
     end
    end
   end
  if event.op=='snapshot_end'and event.committed==true and row then self:_late_snapshot_end(row,event)end
 end
 binding.frame_budget_ms=o.frame_budget_ms or 2;binding.clock=self.views.clock;binding.cooperative_rows=true
 binding.frame_steps=o.frame_steps or 128
 binding.loading=function()return self:loading()end
 binding.tick=function(budget_ms,step_limit)return self:tick(budget_ms,step_limit)end
 binding.stop=function(alive)return self:stop(alive)end
 binding.block_render_entry=function(dim,at)return self:block_render_entry(dim,at)end
 binding.status=function()return self:status()end
 binding.retry_material_block=function(block)
  local n=0;local at={block.x,block.y,block.z}
  for _,region in pairs(self.views.regions)do
   local b=region.window
   if not region.retiring and region.dim==block.dim and at[1]>=b[1]and at[1]<b[4]
    and at[2]>=b[2]and at[2]<b[5]and at[3]>=b[3]and at[3]<b[6]
    and region.scheduler:invalidate_material(block.dim,at)then n=n+1 end
  end
  return n>0
 end
 self.binding=binding;return self
end
-- Complete executable factory for the runtime owner. No external fake installer
-- is required: it invokes the actual companion.install_consumer binding.
function M.compose(o)
 assert(o and o.companion and o.models and o.json and o.context,'Runtime companion/models/JSON/context required')
 for _,name in ipairs({'prepare','commit_transaction','discard','unload'})do assert(type(o.models[name])=='function','Actual native Models.'..name..' required')end
 local geometry=o.geometry
 if not geometry then
  geometry=dofile(dir..'model_geometry_v'..(o.geometry_version or 2)..'.lua')
  geometry.configure({json=o.json,root=assert(o.asset_root,'Frozen model assets required')})
 end
 local collision=o.collision or dofile(dir..'chunk_collision.lua').new({json=o.json,root=assert(o.root),dll_path=assert(o.collision_dll),
  process_event=o.process_event,log_path=o.log_path,resolve_address=o.resolve_address,native=o.native_collision})
 local adapter=dofile(dir..'chunk_adapter.lua').new({models=o.models,collision=collision,capabilities=o.capabilities,
  collision_verified=o.collision_verified,visual_verified=o.visual_verified,prepare_special=o.prepare_special,
  discard_special=o.discard_special,unload_special=o.unload_special,reset_special=o.reset_special})
 local materials=o.models.capabilities or{}
 adapter.capabilities.fluids=o.models.fluid_visual_pages==true and materials.opaque==true
  and materials.translucent==true and materials.tint==true and materials.animation==true
 local Views=dofile(dir..'chunk_views.lua')
 local views=Views.new({geometry=geometry,adapter=adapter,context=o.context,session=o.world_session or o.companion.world.session,
  context_alive=o.context_alive,visuals=o.visuals~=false,view_player=o.player,max_regions=o.max_regions or 4,
  frame_budget_ms=o.frame_budget_ms or 2,frame_steps=o.frame_steps or 128,clock=o.clock})
 local options={};for k,v in pairs(o)do options[k]=v end
 options.geometry=geometry;options.views=views;options.collision=collision
 local bridge=M.new(options)
 local initial_ticket
 if o.initial_view then initial_ticket=bridge:prepare_view(o.initial_view)
 else
  -- A saved non-home MC view needs this real owner before the server can
  -- inspect/recycle historical, unreferenced arenas and issue its mapping.
  -- This path allocates no region, ticket, native actor or readiness proof.
  assert(o.owner_only==true and o.world_session==o.companion.world.session,
   'Explicit current-world cold owner required')
  assert(not o.companion.chunk_consumer,'Existing native consumer must finish its own cleanup')
  local context=assert(o.context());assert(context:IsValid(),'Actual native owner context required')
 end
 bridge:install()
 local api={bridge=bridge,views=views,adapter=adapter,collision=collision,initial_ticket=initial_ticket,companion_driven=true}
 -- The original companion callback already drives work. Feature ticks inspect
 -- state instead of doubling the native frame budget or creating another timer.
 function api.tick()return bridge:status()end
 function api.status()return bridge:status()end
 function api.stop(context_alive)return bridge:stop(context_alive==true)end
 api.view={prepare_view=function(r)return bridge:prepare_view(r)end,readiness=function(t)return bridge:readiness(t)end,
  activate=function(t)return bridge:activate(t)end,release=function(t)return bridge:release(t)end,
  abandon=function(t)return bridge:release(t)end,can_recycle=function(id,f)return bridge:can_recycle(id,f)end,
  retirement_status=function(id,f)return bridge:retirement_status(id,f)end}
 return api
end
function Bridge:_attach_adapter()
 local a=self.views.adapter;local o=self.options;local models=self.models
 local old_prepare=a.prepare_special;local old_discard=a.discard;local old_unload=a.unload
 a.prepare_special=function(ctx,origin,kind,entry,packet)
  if kind~='dynamic'then
   assert(old_prepare,'Unbaked '..kind..' requires an existing verified native adapter')
   return old_prepare(ctx,origin,kind,entry,packet)
  end
  assert(type(models.prepare_block)=='function','Native Models.prepare_block clip/part binding required')
  local h=models.prepare_block(ctx,origin,entry,packet)
  local event=self.block_events[block_key(packet.dimension,entry.at)]
  if event and models.block_event then models.block_event(event)end
  return{kind='dynamic',native=h,at=G.clone(entry.at),block=entry.block,
   revision=packet.revision,generation=packet.generation,fence=G.clone(packet.fence)}
 end
 a.commit=function(fresh,old,packet)
  self:before_commit(packet);old=old or{visual={},collision={},special={}}
  local scene_plan=self:_scene_plan(fresh,packet)
  local result
  if o.commit_special_transaction then result=o.commit_special_transaction(fresh,old,packet,self)
  else
   local transaction
   if #fresh.collision+#old.collision>0 then
    a.collision_preflight(fresh.collision,old.collision,packet.fence)
    transaction={adapter=o.collision or a.collision_adapter,prepared=fresh.collision,previous=old.collision,expected_fence=packet.fence}
   end
   result=models.commit_transaction(model_list(fresh),model_list(old),transaction)
  end
  assert(result~=false,'Native chunk transaction rejected')
  -- A failed old-handle retirement cannot be reported as a failed PREPARE and
  -- cause the scheduler to discard the already committed replacement colliders.
  local published,why=pcall(self.after_commit,self,fresh,packet,scene_plan)
  if not published then self.error='postcommit scene/retirement fault: '..tostring(why)end
  return fresh
 end
 local function split(handles,discard)
  while #(handles.special or{})>0 do
   local index=#handles.special;local h=handles.special[index]
   if h.kind=='dynamic'and h.native then (discard and models.discard or models.unload)(h.native)
   else
    local action=discard and o.discard_special or o.unload_special
    assert(action,'Explicit special cleanup adapter required');action(h)
   end
   handles.special[index]=nil
  end
 end
 a.discard=function(handles)split(handles,true);return old_discard(handles)end
 a.unload=function(handles)
  local actors={};for _,h in ipairs(handles.visual or{})do actors[h.actor]=true end
  for _,h in ipairs(handles.special or{})do if h.native then actors[h.native.actor]=true end end
  split(handles,false);old_unload(handles)
  for _,scene in pairs(self.scenes)do for k,e in pairs(scene)do if actors[e.model]then scene[k]=nil end end end
 end
 local collision=o.collision or a.collision_adapter
 assert(collision and collision.preflight and collision.commit,'Real compound collision adapter required')
 a.collision_adapter=collision;a.collision_preflight=collision.preflight
end
function Bridge:install()
 assert(not self.installed,'Chunk consumer already installed')
 assert(self.views.adapter.capabilities.collision_compound==true,'Actual compound collision ABI required')
 if self.options.visuals~=false then assert(type(self.models.prepare)=='function'and type(self.models.commit_transaction)=='function','Actual native visual transaction API required')end
 assert(self.companion.install_consumer(self.binding)==true,'Companion did not switch its real consumer')
 self.installed=true;return true
end
function Bridge:_covered(dim,at)
 for _,r in pairs(self.views.regions)do if not r.retiring and r.refs>0 and r.dim==dim and inside(at,r.window)then return true end end
 return false
end
function Bridge:filter_legacy(kind,at,g)
 if not self.installed then return true end
 local dim=g and g.dim or self.world.dimension
 if not self:_covered(dim,at)then return true end
 -- Dynamic models/signs/entity skins are moved through the existing native
 -- pipeline as per-block special handles; no renderer or new timer is invented.
 self.stats.legacy_suppressed=self.stats.legacy_suppressed+1;return false
end
function Bridge:_classify(g)
 if g.dynamic or g.render_kind=='moving_block'then return'dynamic'end
 if g.render_kind=='fluid'and self.models.fluid_visual_pages==true then return'static'end
 local signature=G.stable({id=g.id,state=g.state,properties=g.properties})
 if self.class_cache[signature]then return self.class_cache[signature]end
 local groups=self.geometry.geometry(g.id,g.state,g.at[1],g.at[2],g.at[3])
 local kind='static'
 if not groups then kind='fallback'
 elseif sign_body(g)then
  for _,group in ipairs(groups)do if present(group.animation_clip)then kind='dynamic';break end end
 else for _,group in ipairs(groups)do if(group.fluid_visual~=true and present(group.part))or present(group.block_entity)or present(group.animation_clip)then kind='dynamic';break end end end
 self.class_cache[signature]=kind;return kind
end
function Bridge:_transform(row,checkpoint)
 if self.options.visuals==false then return row end -- Collision-only server never queries visual model assets.
 local out={};for k,v in pairs(row)do out[k]=v end
 if row.ops then
  out.ops={};for _,op in ipairs(row.ops)do
   if checkpoint then checkpoint()end
   local g={};for k,v in pairs(op)do g[k]=v end
   if op.op=='upsert'or op.op=='set'then
    local kind=self:_classify(op);if kind=='static'then
     g.chunk_visual='static'
     if sign_body(op)then g.chunk_model_lookup=true;g.chunk_rigid_model=true end
    end
   end
   out.ops[#out.ops+1]=g
  end
 end
 return out
end
-- A late attachment can receive an authoritative end after its native begin/body
-- were already consumed by World. Only that reducer's real committed receipt can
-- seed a missing native stage; this never invents snapshot or readiness evidence.
function Bridge:_late_snapshot_end(row,life)
 local r=self.world:committed_snapshot(life.snapshot)
 if type(life.bounds)~='table'or#life.bounds~=6 or not r or type(r.bounds)~='table'or#r.bounds~=6 or r.committed~=true or r.snapshot~=life.snapshot or r.session~=row.session or r.session~=self.world.session
  or r.generation~=self.world.generation or r.dim~=(row.dim or'minecraft:overworld')or r.player~=life.player or r.end_seq~=row.seq
  or r.end_seq<(self.world.last_gap_seq or 0)or G.stable(r.bounds)~=G.stable(life.bounds)then return end
 for _,region in pairs(self.views.regions)do
  local child=region.scheduler
  local stage=child.snapshots[r.snapshot]
  if stage and stage.ending and stage.session==r.session and stage.dim==r.dim and stage.player==r.player
   and stage.end_seq==r.end_seq and G.stable(stage.source_bounds or stage.bounds)==G.stable(r.bounds)then
   -- A real completion may precede a long native plan. Keep this tiny exact
   -- receipt until that plan finishes, even after World's 256-entry cache rotates.
   stage.reducer_receipt=r
  end
  if not region.retiring and region.refs>0 and region.dim==r.dim and not child.snapshots[r.snapshot]then
   local ticket
   for _,t in pairs(self.views.tickets)do
    if t.region==region and not t.released and t.generation==self.views.generation and t.world_session==r.session
     and(not t.player or not r.player or t.player==r.player)then ticket=t;break end
   end
   local exists=false
   for _,coverage in ipairs(child.coverage)do
    if coverage.snapshot==r.snapshot and coverage.seq==r.end_seq and coverage.session==r.session
     and coverage.generation==child.generation then exists=true;break end
   end
   if not exists then for _,job in ipairs(self.bootstrap)do
    if job.ticket.region==region then for _,receipt in ipairs(job.receipts)do
     if receipt.snapshot==r.snapshot and receipt.end_seq==r.end_seq then exists=true;break end
    end end
    if exists then break end
   end end
   if ticket and not exists then
    self.bootstrap[#self.bootstrap+1]={ticket=ticket,late_region=region,late_generation=child.generation,
     phase='world',column_index=1,cell_index=1,chunk_index=1,native_index=1,seen={},base_seq=row.seq,
     receipts={G.clone(r)},receipt_index=1,world_generation=self.world.generation,world_session=r.session,scanned=0}
    region.commit_hold='companion_bootstrap'
   end
  end
 end
end
local function route_row(self,row,accepted,reason,checkpoint)
 if not self.installed or row.t~='blocks'then return true end
 if accepted~=true then self.error='World reducer rejected row: '..tostring(reason);return false,self.error end
 if reason=='duplicate'or reason=='retired_session'or reason=='legacy_after_v2' then return true end
 if row.session and self.views.session and row.session~=self.views.session then
  -- Leave existing native resources visible/solid. A new binding must stage a
  -- replacement world explicitly; never erase it just because MC reattached.
  self.error='world_session_changed_requires_staged_rebind';return false,self.error
 end
 local dimension=row.dim or'minecraft:overworld';local body_tickets={}
 -- Private metadata candidates; no counter changes until the whole native route succeeds.
 if row.v==2 and row.session==self.world.session and row.seq==self.world.seq and not self.world.needs_resync then
  for _,t in pairs(self.views.tickets)do
   local p=t._companion_body_rows
   if p and not t.released and t.world_session==row.session and t.dim==dimension
    and t.generation==self.views.generation and p.world_generation==self.world.generation
    and row.seq>p.last_seq then body_tickets[#body_tickets+1]={ticket=t,progress=p}end
   if checkpoint then checkpoint()end
  end
 end
 for _,op in ipairs(row.ops or{})do
  if not op.snapshot then self.latest[block_key(dimension,op.at)]=row.seq or self.world.seq
  else
   local s=self.world.snapshots[op.snapshot]
   if s and not s.ending and s.session==row.session and s.generation==self.world.generation and s.dim==dimension then
    for _,c in ipairs(body_tickets)do
     local t=c.ticket
     if s.player==t.player and t.player and op.at and inside(op.at,t.required_bounds)then c.body=true;c.snapshot=op.snapshot;c.begin_seq=s.begin_seq end
    end
   end
  end
  if checkpoint then checkpoint()end
 end
 for _,e in ipairs(row.lifecycle or{})do if e.op=='block_event'then
  local event={};for k,v in pairs(e)do event[k]=v end;event.dim=row.dim;event.session=row.session
  self.block_events[block_key(dimension,event.at)]=event
 end end
 local ok,why=self.views:ingest(self:_transform(row,checkpoint),checkpoint);if ok==false and why~='stale'then self.error=why;return false,why end
 -- Publication has returned successfully on the original flow. No offset, partial
 -- decoder work, rejected/duplicate row or other player's snapshot is progress.
 if ok==true and not self.error and not self.world.needs_resync and row.session==self.world.session and row.seq==self.world.seq then
  for _,c in ipairs(body_tickets)do
   local t,p=c.ticket,c.progress;local stage=c.snapshot and c.ticket.region.scheduler.snapshots[c.snapshot]
   if c.body and stage and stage.dim==t.dim and stage.player==t.player and stage.begin_seq==c.begin_seq and self.views.tickets[t.id]==t and not t.released and t._companion_body_rows==p
    and t.generation==self.views.generation and p.world_generation==self.world.generation
    and t.region.scheduler.last_seq==row.seq and row.seq>p.last_seq then p.rows=p.rows+1;p.last_seq=row.seq end
  end
 end
 self.stats.rows=self.stats.rows+1;return true
end
function Bridge:on_row(row,accepted,reason,checkpoint)
 if not checkpoint then return route_row(self,row,accepted,reason)end
 assert(not self.reader_row,'Another row owns companion preparation')
 self.reader_row={session=row.session,dim=row.dim or'minecraft:overworld',seq=row.seq}
 -- Lua 5.4 pcall is yieldable. Readiness is fenced until the whole route returns;
 -- the coroutine is only resumed by the real journal owner's game-thread timer.
 local ok,r,why=pcall(route_row,self,row,accepted,reason,checkpoint)
 self.reader_row=nil
 if not ok then error(r,0)end
 return r,why
end
function Bridge:prepare_view(req)
 local ticket=self.views:prepare_view(req)
 self.region_mappings[ticket.region_id]={mapping=G.clone(ticket.mapping),dim=ticket.dim,window=G.clone(ticket.region.window)}
 ticket.region.commit_hold='companion_bootstrap'
 local receipts={}
 -- World retains at most 256 genuine receipts; cell collection is never here.
 for _,r in pairs(self.world.committed_snapshots or{})do
  if r.committed and r.session==req.world_session and r.dim==req.dim and r.end_seq>=(self.world.last_gap_seq or 0)
   and(not r.player or not req.player or r.player==req.player)then receipts[#receipts+1]=G.clone(r)end
 end
 ticket._companion_bootstrap={session_id=req.session_id,mc_epoch=req.mc_epoch,base_seq=self.world.seq,scanned=0,completed=false}
 ticket._companion_body_rows={session_id=req.session_id,mc_epoch=req.mc_epoch,world_generation=self.world.generation,base_seq=self.world.seq,last_seq=self.world.seq,rows=0}
 self.bootstrap[#self.bootstrap+1]={ticket=ticket,phase='world',column_index=1,cell_index=1,seen={},scanned=0,
  base_seq=self.world.seq,receipts=receipts,receipt_index=1,world_generation=self.world.generation,world_session=req.world_session}
 return ticket
end
function Bridge:_bootstrap_pop(job)
 table.remove(self.bootstrap,1)
 local pending=false;for _,other in ipairs(self.bootstrap)do if other.ticket.region==job.ticket.region then pending=true;break end end
 if not pending then job.ticket.region.commit_hold=nil end
end
function Bridge:_seed_cell(job,at)
 local region=job.ticket.region;local r=job.late_region and job.receipts[1]
 if not inside(at,region.window)or(r and not inside(at,r.bounds))then return end
 local k=at_key(at);if job.seen[k]then return end;job.seen[k]=true;job.scanned=job.scanned+1
 local latest=self.latest[block_key(region.dim,at)]
 if latest and latest>job.base_seq then return end
 local current=self.world:get(region.dim,table.unpack(at))
 if current then
  local op=G.clone(current);op.op='upsert'
  job.blocks[#job.blocks+1]=self:_transform({ops={op}}).ops[1]
 elseif r then job.clears[#job.clears+1]=G.clone(at)end
end
function Bridge:_seed_unit(job)
 local region=job.ticket.region;local world=self.world.worlds[region.dim]
 if job.phase=='world'then
  local id=world and world.column_keys[job.column_index]
  if not id then job.phase=job.late_region and'native'or'receipts';return end
  local column=world.block_columns[id];local b=job.late_region and job.receipts[1].bounds or region.window
  local intersects_column=column and column.x*16<b[4]and column.x*16+16>b[1]and column.z*16<b[6]and column.z*16+16>b[3]
  if not intersects_column then job.column_index=job.column_index+1;job.cell_index=1;return end
  local k=column.keys[job.cell_index]
  if not k then job.column_index=job.column_index+1;job.cell_index=1;return end
  job.cell_index=job.cell_index+1;local g=column.blocks[k]
  if g then self:_seed_cell(job,g.at)end
 elseif job.phase=='native'then
  local child=region.scheduler;local k=child.chunk_keys[job.chunk_index]
  if not k then job.phase='receipts';return end
  local ch=child.chunks[k];local b=job.receipts[1].bounds
  if not ch or ch.dimension~=region.dim or not intersects({ch.at[1],ch.at[2],ch.at[3],ch.at[1]+child.size,ch.at[2]+child.size,ch.at[3]+child.size},b)then
   job.chunk_index=job.chunk_index+1;job.native_index=1;return
  end
  local index=ch.block_keys[job.native_index]
  if index==nil then job.chunk_index=job.chunk_index+1;job.native_index=1;return end
  local g=ch.blocks[index];job.native_index=job.native_index+1
  if g then self:_seed_cell(job,g.at)end
 elseif job.phase=='receipts'then
  -- Flush cell work before a receipt enters the scheduler's real native wait.
  if #job.blocks+#job.clears>0 then return true end
  local r=job.receipts[job.receipt_index]
  if not r then
   if not job.late_region then
    local progress=job.ticket._companion_bootstrap;progress.scanned=job.scanned;progress.total=job.scanned;progress.completed=true
   end
   self:_bootstrap_pop(job);return false,true
  end
  job.receipt_index=job.receipt_index+1;local current=self.world:committed_snapshot(r.snapshot)
  local b=clip(r.bounds,region.window)
  if b and current and current.committed==true and current.session==r.session and current.generation==self.world.generation
   and current.end_seq==r.end_seq and r.end_seq>=(self.world.last_gap_seq or 0)then region.scheduler:adopt_committed_snapshot(current,b)end
 end
end
function Bridge:_seed_one(deadline,max_units)
 local job=self.bootstrap[1];if not job then return 0 end
 local region=job.ticket.region;local child=region.scheduler
 if job.ticket.released or job.ticket.generation~=self.views.generation or self.views.regions[region.id]~=region
  or region.retiring or region.refs==0 or self.world.session~=job.world_session or self.world.generation~=job.world_generation
  or(job.late_region and(child.generation~=job.late_generation or job.receipts[1].end_seq<(self.world.last_gap_seq or 0)))then self:_bootstrap_pop(job);return 1 end
 job.blocks={};job.clears={};local units=0;local finished
 while units<(max_units or self.options.seed_blocks_per_tick or 32)and self.views.clock()<deadline do
  local flush;flush,finished=self:_seed_unit(job);units=units+1
  if flush or finished then break end
 end
 if #job.blocks+#job.clears>0 then
  child:apply_blocks(region.dim,job.blocks,job.clears);self.stats.seeded_blocks=self.stats.seeded_blocks+#job.blocks
 end
 if not job.late_region then job.ticket._companion_bootstrap.scanned=job.scanned end
 job.blocks=nil;job.clears=nil;return units
end
function Bridge:before_commit(packet)
 assert(self.installed and not self.error,'Chunk bridge is not accepting commits')
 assert(packet.fence and packet.fence.world_session==self.world.session,'Stale authoritative world session')
 assert(packet.generation==self.views.generation,'Stale bridge renderer generation')
 local region=assert(self.views.regions[packet.region_id],'Region retired before chunk commit')
 assert(region.refs>0 and not region.retiring,'Region reference released before commit')
end
function Bridge:_legacy_keys(packet)
 local region=self.views.regions[packet.region_id]
 if not region or not same_origin(region.mapping.origin,self.legacy_origin)then return{}end
 local result={};local target=section_key(packet.dimension,packet.at,self.size)
 for k,e in pairs(self.companion.actors)do local at=entry_at(k,e);local dim=e.dim or self.legacy_dimension
  if at and dim==packet.dimension and section_key(dim,at,self.size)==target then result[#result+1]=k end
 end
 table.sort(result);return result
end
function Bridge:_retire(task)
 local ok,result=pcall(self.companion.retire_legacy,task.section,task.keys,'both')
 if not ok then task.error=tostring(result);return false end
 if not result or result.ok~=true then task.error=result and(result.error or G.stable(result.errors))or'Legacy retirement did not confirm success';return false end
 task.error=nil;self.stats.retired_sections=self.stats.retired_sections+1;return true
end
function Bridge:_scene_plan(fresh,packet)
 local plan={}
 for k,record in pairs(packet.static_model_blocks or{})do
  local native={};for page in pairs(record.pages)do native[#native+1]=assert(fresh.visual[page],'Batched sign body native page missing')end
  assert(#native>0 and record.faces>0,'Batched sign body has no contributed geometry')
  local g=assert(self.world:get(packet.dimension,table.unpack(record.at)),'Static sign block disappeared before commit')
  assert(g.id==record.id and g.state==record.state,'Static sign state changed before commit')
  plan[k]={at=record.at,dim=packet.dimension,model=native[1].actor,model_component=native[1].component,
   model_status='rendered',id=g.id,visible=g.visible~=false,render_signature=self.render_signature(g),
   signature=self.companion.geometry_signature(g),native_handle=native[1],native_handles=native,
   revision=packet.revision,batched=true,contributed_faces=record.faces}
 end
 for _,h in ipairs(fresh.special or{})do if h.kind=='dynamic'then
  -- Encode the reducer-owned value through its OWN JSON provider, not the
  -- normalized renderer copy which may have a different array/null metatable.
  local g=assert(self.world:get(packet.dimension,table.unpack(h.at)),'Dynamic block disappeared before commit')
  assert(g.id==h.block.id and g.state==h.block.state,'Dynamic block state changed before commit')
  plan[at_key(h.at)]={at=h.at,dim=packet.dimension,model=h.native.actor,model_component=h.native.component,
   model_status='rendered',id=g.id,visible=g.visible~=false,render_signature=self.render_signature(g),
   signature=self.companion.geometry_signature(g),native_handle=h.native,revision=packet.revision}
 end end
 return plan
end
function Bridge:after_commit(fresh,packet,scene_plan)
 local scene=self.scenes[packet.region_id]or{};self.scenes[packet.region_id]=scene
 -- Replace only this section's scene identities; shared static actor handles are
 -- never inserted into companion.actors, so old stop/clear cannot destroy them twice.
 local target=section_key(packet.dimension,packet.at,self.size)
 for k,e in pairs(scene)do if section_key(e.dim,e.at,self.size)==target then scene[k]=nil end end
 for k,entry in pairs(scene_plan or{})do scene[k]=entry end
 local keys=self:_legacy_keys(packet)
 if #keys>0 then
  local id=packet.region_id..':'..target
  local task={section={at=G.clone(packet.at),dim=packet.dimension,region_id=packet.region_id,fence=G.clone(packet.fence)},keys=keys}
  if self:_retire(task)then self.retirements[id]=nil else self.retirements[id]=task end
 end
 self.stats.commits=self.stats.commits+1
end
function Bridge:loading()
 -- Trusted current reducer/native state only; no incoming row budget/timeout.
 -- Backlog is handled independently by its sole journal reader after rollback.
 if self.companion.pending_view or self.world.pending_view or next(self.world.snapshots)or #self.bootstrap>0 then return true end
 for _,region in pairs(self.views.regions)do if next(region.scheduler.snapshots)then return true end end
 return false
end
function Bridge:tick(budget_ms,step_limit)
 if not self.installed then return end
 if self.reader_row then return{steps=0,elapsed_ms=0,pending=self.views:status().pending}end
 local clock=self.views.clock;local start=clock();local default=self.options.frame_budget_ms or 2
 -- Loading work is still limited by the same elapsed-time allowance. World
 -- ENDs and geometry both advance per ordinary cell; let those cheap units use
 -- that allowance instead of carrying a 128-unit ceiling into every callback.
 local loading=self:loading()
 local limit=loading and math.max(12,default)or default
 local budget=math.max(0,math.min(limit,budget_ms or default))
 local deadline=start+budget/1000;local max_steps=self.options.frame_steps or 128
 if loading then max_steps=math.max(max_steps,4096)end
 if step_limit~=nil then max_steps=math.max(0,math.min(max_steps,step_limit))end
 if self.error then
  -- Rebind errors fence native work, while the same journal owner still finishes
  -- the authoritative new session for a subsequent explicitly staged binding.
  local logical=self.world:tick(budget,max_steps)
  return{error=self.error,pending=self.views:status().pending,steps=logical.steps,elapsed_ms=(clock()-start)*1000}
 end
 -- The original companion calls this once. World finalization, bootstrap scans,
 -- and native chunk work all spend this same frame allowance.
 local logical=self.world:tick(budget/2,max_steps>0 and math.max(1,max_steps//2)or 0);local steps=logical.steps
 if steps<max_steps and clock()<deadline then steps=steps+self:_seed_one(deadline,math.min(self.options.seed_blocks_per_tick or 32,max_steps-steps))end
 local result=self.views:tick(math.max(0,(deadline-clock())*1000),math.max(0,max_steps-steps))
 steps=steps+result.steps
 -- Existing retirement retries also use the remaining allowance.
 if steps<max_steps and clock()<deadline then for id,task in pairs(self.retirements)do
  self.stats.retirement_retries=self.stats.retirement_retries+1
  if self:_retire(task)then self.retirements[id]=nil end
  steps=steps+1;break
 end end
 result.steps=steps;result.elapsed_ms=(clock()-start)*1000;return result
end
function Bridge:block_render_entry(dim,at)
 local t=self.views.active_view
 if not t or t.released or t.dim~=dim then return nil end
 return(self.scenes[t.region_id]or{})[at_key(at)]
end
function Bridge:readiness(ticket)
 local proof=self.views:readiness(ticket)
 if self.views.options.reader_row_pending()then proof.ready=false;proof.errors[#proof.errors+1]='companion_reader_row_pending'end
 if ticket._companion_bootstrap then
  local progress=G.clone(ticket._companion_bootstrap)
  progress.ticket_id=ticket.id;progress.world_session=ticket.world_session;progress.dim=ticket.dim;progress.view=ticket.view
  progress.region_id=ticket.region_id;progress.generation=ticket.generation
  progress.session_generation=ticket.session_generation;progress.player=ticket.player;proof.companion_bootstrap=progress
 end
 if ticket._companion_body_rows and ticket._companion_body_rows.world_generation==self.world.generation
  and ticket.world_session==self.world.session and self.views.tickets[ticket.id]==ticket and not ticket.released then
  local p=G.clone(ticket._companion_body_rows)
  p.ticket_id=ticket.id;p.world_session=ticket.world_session;p.dim=ticket.dim;p.view=ticket.view
  p.region_id=ticket.region_id;p.generation=ticket.generation;p.player=ticket.player;p.session_generation=ticket.session_generation
  proof.companion_body_rows=p
 end
 if self.error then proof.errors[#proof.errors+1]=self.error end
 for _,job in ipairs(self.bootstrap)do
  if job.late_region==ticket.region then proof.snapshots_pending=proof.snapshots_pending+1;proof.ready=false
  elseif not job.late_region and job.ticket==ticket then proof.snapshots_pending=proof.snapshots_pending+1;proof.errors[#proof.errors+1]='companion_bootstrap_pending'end
 end
 for _,task in pairs(self.retirements)do if task.section.region_id==ticket.region_id then proof.errors[#proof.errors+1]='legacy_retirement_pending: '..tostring(task.error)end end
 for _,stage in pairs(self.world.snapshots or{})do if stage.dim==ticket.dim then
  local a,b=stage.bounds,ticket.required_bounds
  if a[1]<b[4]and a[4]>b[1]and a[2]<b[5]and a[5]>b[2]and a[3]<b[6]and a[6]>b[3]then
   proof.snapshots_pending=proof.snapshots_pending+1;proof.errors[#proof.errors+1]='authoritative_snapshot_pending'
  end
 end end
 if self.world.needs_resync then proof.errors[#proof.errors+1]='authoritative_world_resync_required'end
 proof.ready=proof.ready and #proof.errors==0;return proof
end
-- Continuous play consumes the old actual active scene while a new revision is
-- private/prepared. This is not preparation readiness and releases no ACK.
function Bridge:committed_scene(ticket,end_committed_only)
 local views=self.views;local region=ticket and ticket.region
 if not self.installed or self.error or views.closed or not region or region.retiring or region.refs<1
  or views.tickets[ticket.id]~=ticket or ticket.released or ticket.generation~=views.generation
  or ticket.world_session~=self.world.session or views.session~=self.world.session
  or views.regions[ticket.region_id]~=region or(not end_committed_only and not ticket.child.active)then return end
 local proof=views:readiness(ticket);local fence=proof.fence
 local child=region.scheduler;local native_region=child.regions[ticket.region_id]
 -- A reused native arena keeps its packet fence while a later logical ticket
 -- selects the same owned scene. Validate that REAL physical fence against
 -- its current child region; never stamp the new logical view onto handles.
 if not native_region or native_region.refs<1 or native_region.dim~=ticket.dim
  or child.views[ticket.child.id]~=ticket.child or ticket.child.released
  or ticket.child.generation~=child.generation or child.generation~=views.generation
  or ticket.child.world_session~=ticket.world_session or child.session~=ticket.world_session then return end
 if not proof.coverage_complete or type(fence)~='table'or fence.world_session~=ticket.world_session
  or fence.dim~=ticket.dim or not math.tointeger(native_region.native_view)or native_region.native_view<1
  or fence.view~=native_region.native_view or fence.mapping~=ticket.region_id then return end
 local b=ticket.required_bounds;local collision=self.options.collision
 if type(self.models.is_active)~='function'or not collision or type(collision.is_active)~='function'then return end
 for _,ch in pairs(child.chunks)do
  if ch.dimension==ticket.dim and intersects({ch.at[1],ch.at[2],ch.at[3],ch.at[1]+child.size,ch.at[2]+child.size,ch.at[3]+child.size},b)then
   if ch.removed then return end
   local packet,active=ch.packet,ch.active
   if packet or active then
    if not packet or not active or packet.generation~=views.generation or packet.world_session~=ticket.world_session
     or packet.region_id~=ticket.region_id or G.stable(packet.fence)~=G.stable(fence)then return end
    for _,h in ipairs(active.special or{})do if h.kind~='dynamic'or not h.native then return end end
    if not self.models.is_active(model_list(active))or not collision.is_active(active.collision)then return end
   end
   -- A newly queued section with no committed packet leaves the preceding
   -- genuinely END-covered empty native space intact until its first commit.
  end
 end
 return{world_session=ticket.world_session,dim=ticket.dim,view=ticket.view,region_id=ticket.region_id,
  generation=views.generation,session_generation=ticket.session_generation,fence=G.clone(fence),
  covered_bounds=G.clone(b),source=end_committed_only and'owned_END_native_scene'or'owned_active_native_scene'}
end
function Bridge:activate(ticket)
 assert(self:readiness(ticket).ready,'Replacement view/legacy retirement not ready')
 self.views:activate(ticket);return true
end
function Bridge:release(ticket)return self.views:release(ticket)end
function Bridge:retirement_status(region_id,expected)
 local status=self.views:retirement_status(region_id,expected)
 if status.state=='stale_fence'then return status end
 for _,task in pairs(self.retirements)do if task.section.region_id==region_id then
  status.can_recycle=false;status.state='legacy_retirement_pending';status.errors.legacy=task.error;return status
 end end
 local recorded=self.region_mappings[region_id]
 if recorded and same_origin(recorded.mapping.origin,self.legacy_origin)then
  for k,e in pairs(self.companion.actors)do local at=entry_at(k,e)
   if at and(e.dim or self.legacy_dimension)==recorded.dim and inside(at,recorded.window)then
    status.can_recycle=false;status.state='legacy_resources_still_owned';return status
   end
  end
 end
 return status
end
function Bridge:can_recycle(region_id,expected)return self:retirement_status(region_id,expected).can_recycle end
function Bridge:stop(context_alive)
 -- Explicit companion stop, never the install/release path.
 self.installed=false
 assert(self.views:close(context_alive)==true,'Region facade cleanup failed')
 self.reader_row=nil;self.scenes={};return true
end
function Bridge:status()
 local pending=0;for _ in pairs(self.retirements)do pending=pending+1 end
 return{version=M.version,installed=self.installed,error=self.error,bootstrap_pending=#self.bootstrap,
  legacy_retirement_pending=pending,world_session=self.world.session,views=self.views:status(),stats=G.clone(self.stats),
  interface_capabilities={compound_collision=self.views.adapter.capabilities.collision_compound,atomic_commit=true},
  acceptance={collision_verified=self.views.adapter.capabilities.collision_verified==true,
   visual_verified=self.views.adapter.capabilities.visual_verified==true}}
end
return M
