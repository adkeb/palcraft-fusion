-- Cooperative chunk execution, snapshot reconciliation and native transaction fencing.
-- adapter methods run only on the caller's Unreal game thread. Tests use a data adapter.
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local G=dofile(dir..'chunk_geometry.lua')
local M={version=1};local Scheduler={};Scheduler.__index=Scheduler
local function key(dim,cx,cy,cz)return #dim..':'..dim..':'..cx..':'..cy..':'..cz end
local function count(t)local n=0;for _ in pairs(t)do n=n+1 end;return n end
local function empty_handles()return{visual={},collision={},special={}}end
local function intersects_chunk(ch,b,size,halo)
 local h=halo or 0
 return ch.at[1]-h<b[4]and ch.at[1]+size+h>b[1]and ch.at[2]-h<b[5]and ch.at[2]+size+h>b[2]and ch.at[3]-h<b[6]and ch.at[3]+size+h>b[3]
end
local function remember_block(ch,index,value)
 -- Stable numeric positions bound sparse END/late-bootstrap work without a
 -- pairs collection or a 4096-cell sweep. Removes keep cursor positions valid.
 if value and not ch.block_seen[index]then ch.block_seen[index]=true;ch.block_keys[#ch.block_keys+1]=index end
end
local function step_phase(ch)
 if ch.cleanup then return'cleanup_retry'end
 if ch.job and(ch.job.revision~=ch.revision)then return'stale_discard'end
 if ch.removed then return'unload'end
 local job=ch.job
 if not job then return'build_init'end
 if job.phase=='build'then return'build_resume'end
 if job.phase=='visual'then return'visual_prepare'end
 if job.phase=='collision'then return'collision_prepare'end
 if job.phase=='special'then return'special_prepare'end
 return job.phase
end
function M.new(options)
 assert(options and options.geometry and options.adapter,'Geometry and adapter required')
 local size,tile=options.chunk_size or 16,options.tile_size or 4
 assert(math.tointeger(size)and math.tointeger(tile)and size>0 and tile>0 and size%tile==0,'Integral tile must divide chunk')
 local self=setmetatable({options=options,geometry=options.geometry,adapter=options.adapter,size=size,tile=tile,
  chunks={},chunk_keys={},chunk_seen={},queue={},head=1,tail=0,snapshots={},coverage={},snapshot_jobs={},snapshot_head=1,snapshot_tail=0,native_snapshots={},native_head=1,native_tail=0,views={},regions={},view_counter=0,session=options.session,generation=1,last_seq=-1,
  clock=options.clock or os.clock,native_epoch=0,stats={changes=0,noops=0,stale_rows=0,cancelled_jobs=0,cancelled_snapshots=0,commits=0,
   prepared_pages=0,tiles_built=0,unloads=0,resets=0,native_calls=0,budget_overruns=0,max_tick_ms=0,
   step_timing={clock='os.clock (same runtime CRT)',phases={},peak=nil}},errors={}},Scheduler)
 return self
end
function Scheduler:_chunk(dim,x,y,z,create)
 local cx,cy,cz=G.chunk_coords(x,y,z,self.size);local k=key(dim,cx,cy,cz);local ch=self.chunks[k]
 if not ch and create then
  ch={key=k,dimension=dim,at={cx*self.size,cy*self.size,cz*self.size},coords={cx,cy,cz},blocks={},block_keys={},block_seen={},count=0,
   dirty={},tiles={},revision=0,generation=self.generation};self.chunks[k]=ch
  if not self.chunk_seen[k]then self.chunk_seen[k]=true;self.chunk_keys[#self.chunk_keys+1]=k end
 end
 return ch
end
function Scheduler:get(dim,x,y,z)
 local ch=self:_chunk(dim,x,y,z);return ch and ch.blocks[G.local_index(x,y,z,self.size)]
end
function Scheduler:_enqueue(ch)
 if ch.queued then return end
 ch.queued=true;self.tail=self.tail+1;self.queue[self.tail]=ch
end
function Scheduler:_wake_snapshot_builds(s)
 local waiting=s.waiting_builds;s.waiting_builds=nil
 for k in pairs(waiting or{})do
  local ch=self.chunks[k]
  if ch and not ch.removed then self:_enqueue(ch)end
 end
end
function Scheduler:_touch(dim,x,y,z,touched)
 local ch=self:_chunk(dim,x,y,z);if not ch or ch.removed then return end
 ch.dirty[G.tile_index(x,y,z,self.size,self.tile)]=true;touched[ch]=true
end
function Scheduler:_change(dim,at,block,touched)
 local x,y,z=table.unpack(at);local ch=self:_chunk(dim,x,y,z,block~=nil)
 if not ch then self.stats.noops=self.stats.noops+1;return end
 local index=G.local_index(x,y,z,self.size);local old=ch.blocks[index]
 remember_block(ch,index,block)
 if(old and block and old.signature==block.signature)or(not old and not block)then
  if block then ch.blocks[index]=block end -- Refresh logical metadata without rebuilding unchanged render/physics.
  self.stats.noops=self.stats.noops+1;return
 end
 ch.removed=nil;ch.blocks[index]=block;ch.count=ch.count+(block and 1 or 0)-(old and 1 or 0)
 self:_touch(dim,x,y,z,touched)
 for _,d in pairs(G.directions)do self:_touch(dim,x+d[1],y+d[2],z+d[3],touched)end
 self.stats.changes=self.stats.changes+1
end
function Scheduler:_publish(touched)
 for ch in pairs(touched)do
  ch.revision=ch.revision+1;ch.error=nil;self.errors[ch.key]=nil;self:_enqueue(ch)
  local s=self.snapshot_jobs[self.snapshot_head]
  local shadow=s and s.shadows and not s.swapped and s.shadows[ch.key]
  if shadow then
   shadow.revision=ch.revision+(s.touched[ch.key]and 1 or 0)
   for index in pairs(ch.dirty)do shadow.dirty[index]=true end
   if not s.owns_blocks[ch.key]then shadow.blocks=ch.blocks;shadow.block_keys=ch.block_keys;shadow.block_seen=ch.block_seen;shadow.count=ch.count;shadow.removed=ch.removed end
  end
  -- A delta/material retry can dirty a section which an END native cursor has
  -- already inspected. Restart that proof before publishing any coverage.
  for _,native in pairs(self.snapshots)do
   if native.swapped and native.dim==ch.dimension and intersects_chunk(ch,native.bounds,self.size)then native.native_restart=true end
  end
 end
end
-- Private application of values already returned by this module's G.normalize.
-- Incoming producer signatures never select this path. Clear coordinates still
-- validate as a whole before the original change/publish operations.
local function apply_normalized(self,dim,normalized,clears)
 assert(type(dim)=='string','Dimension string required')
 for _,at in ipairs(clears or{})do assert(#at==3,'Clear coordinate');for _,n in ipairs(at)do assert(math.tointeger(n),'Integral clear coordinate')end end
 local touched={}
 for _,at in ipairs(clears or{})do self:_change(dim,at,nil,touched)end
 for _,b in ipairs(normalized)do self:_change(dim,b.at,b,touched)end
 self:_publish(touched);return true
end
function Scheduler:apply_blocks(dim,blocks,clears)
 dim=dim or'minecraft:overworld';assert(type(dim)=='string','Dimension string required')
 -- Public input still validates every complete block before changing state.
 local normalized={};for i,b in ipairs(blocks or{})do normalized[i]=G.normalize(b)end
 return apply_normalized(self,dim,normalized,clears)
end
function Scheduler:unload(dim,cx,cy,cz)
 for id,s in pairs(self.snapshots)do local b=s.bounds
  if s.dim==dim and b[1]<(cx+1)*self.size and b[4]>cx*self.size and b[3]<(cz+1)*self.size and b[6]>cz*self.size
   and(cy==nil or(b[2]<(cy+1)*self.size and b[5]>cy*self.size))then
   self.snapshots[id]=nil;self:_wake_snapshot_builds(s)
  end
 end
 for i=#self.coverage,1,-1 do local c=self.coverage[i];local b=c.bounds
  if c.dim==dim and b[1]<(cx+1)*self.size and b[4]>cx*self.size and b[3]<(cz+1)*self.size and b[6]>cz*self.size and(cy==nil or(b[2]<(cy+1)*self.size and b[5]>cy*self.size))then table.remove(self.coverage,i)end
 end
 local selected={}
 for _,ch in pairs(self.chunks)do if ch.dimension==dim and ch.coords[1]==cx and ch.coords[3]==cz and(cy==nil or ch.coords[2]==cy)then selected[#selected+1]=ch end end
 local touched={}
 for _,ch in ipairs(selected)do
  for _,b in pairs(ch.blocks)do for _,d in pairs(G.directions)do self:_touch(dim,b.at[1]+d[1],b.at[2]+d[2],b.at[3]+d[3],touched)end end
  ch.blocks={};ch.block_keys={};ch.block_seen={};ch.count=0;ch.removed=true;ch.revision=ch.revision+1;self:_enqueue(ch);touched[ch]=nil
  -- An adjacent section may have a metadata-only shadow in another END. An
  -- unload supersedes that shadow and must survive its later map publication.
  for _,s in pairs(self.snapshots)do if s.next_chunks and not s.swapped and s.next_chunks[ch.key]then
   s.next_chunks[ch.key]=ch;s.shadows[ch.key]=nil;s.owns_blocks[ch.key]=nil;s.touched[ch.key]=nil;s.published[ch.key]=nil
  end end
 end
 self:_publish(touched);return true
end
function Scheduler:_discard(job)
 if job and job.prepared and(#job.prepared.visual+#job.prepared.collision+#job.prepared.special)>0 then
  self.adapter.discard(job.prepared);self.stats.native_calls=self.stats.native_calls+1
 end
end
-- Use context_alive=false after Unreal world travel: stale UObject handles are
-- abandoned through adapter.reset, never dereferenced or destroyed in the new world.
function Scheduler:reset(session,keep_world,context_alive)
 for _,ch in pairs(self.chunks)do if context_alive then
  if ch.cleanup then self:_discard({prepared=ch.cleanup})end
  self:_discard(ch.job);if ch.active then self.adapter.unload(ch.active)end
 end end
 if self.adapter.reset then self.adapter.reset(self.generation+1,context_alive==true)end
 self.generation=self.generation+1;self.session=session;self.last_seq=-1;self.snapshots={};self.snapshot_jobs={};self.snapshot_head=1;self.snapshot_tail=0;self.native_snapshots={};self.native_head=1;self.native_tail=0;self.coverage={};self.views={};self.regions={};self.active_view=nil;self.queue={};self.head=1;self.tail=0;self.errors={};self.work_turn=nil;self.native_epoch=self.native_epoch+1
 if not keep_world then self.chunks={};self.chunk_keys={};self.chunk_seen={}
 else for _,ch in pairs(self.chunks)do
  ch.active=nil;ch.packet=nil;ch.job=nil;ch.cleanup=nil;ch.queued=nil;ch.removed=nil;ch.error=nil;ch.snapshot_barrier=nil;ch.snapshot_barrier_revision=nil;ch.snapshot_invalid_revision=nil;ch.tiles={};ch.dirty={}
  ch.revision=ch.revision+1;ch.generation=self.generation
  for _,b in pairs(ch.blocks)do ch.dirty[G.tile_index(b.at[1],b.at[2],b.at[3],self.size,self.tile)]=true end
  if ch.count>0 then self:_enqueue(ch)end
 end end
 self.stats.resets=self.stats.resets+1;return true
end
function Scheduler:reconnect(context_alive)return self:reset(self.session,true,context_alive)end
local function inside(at,bounds)
 return at[1]>=bounds[1]and at[2]>=bounds[2]and at[3]>=bounds[3]and at[1]<bounds[4]and at[2]<bounds[5]and at[3]<bounds[6]
end
local function bounds_ok(b)
 if type(b)~='table'or #b~=6 then return false end
 for i=1,6 do if not math.tointeger(b[i])then return false end end
 return b[1]<b[4]and b[2]<b[5]and b[3]<b[6]
end
local function shallow(value)local out={};for k,v in pairs(value or{})do out[k]=v end;return out end
-- The actual exclusive snapshot bounds identify every affected section,
-- including empty ones. END planning/proofs need not rescan the whole region.
local function snapshot_section(self,s,index)
 local size=self.size
 local scope=s.section_scope
 if not scope then
  local b=s.bounds;local x,y,z=G.chunk_coords(b[1],b[2],b[3],size)
  local hx,hy,hz=G.chunk_coords(b[4]-1,b[5]-1,b[6]-1,size)
  scope={x=x,y=y,z=z,nx=hx-x+1,ny=hy-y+1,nz=hz-z+1}
  -- Preserve the original sparse occupied cursor for unusually wide bounds;
  -- these checks also avoid multiplying an unbounded three-axis span.
  local known=#self.chunk_keys
  scope.direct=scope.nx<=known and scope.ny<=known/scope.nx and scope.nz<=known/(scope.nx*scope.ny)
  s.section_scope=scope
 end
 if not scope.direct then return self.chunk_keys[index]end
 local n=index-1;if n>=scope.nx*scope.ny*scope.nz then return end
 local x=scope.x+n%scope.nx;local z=scope.z+(n//scope.nx)%scope.nz
 local y=scope.y+n//(scope.nx*scope.nz)
 return key(s.dim,x,y,z)
end
function Scheduler:_snapshot_chunk(s,at,metadata_only)
 local cx,cy,cz=G.chunk_coords(at[1],at[2],at[3],self.size)
 local k=key(s.dim,cx,cy,cz);local ch=s.shadows[k]
 if ch then return ch end
 local base=self.chunks[k]
 if base then
  ch=shallow(base);ch.dirty=shallow(base.dirty)
  if not metadata_only then ch.blocks={};ch.block_keys={};ch.block_seen={};ch.count=0;s.copy_chunks[#s.copy_chunks+1]={base=base,ch=ch,index=1}end
 else
  ch={key=k,dimension=s.dim,at={cx*self.size,cy*self.size,cz*self.size},coords={cx,cy,cz},blocks={},block_keys={},block_seen={},count=0,
   dirty={},tiles={},revision=0,generation=self.generation}
 end
 s.shadows[k]=ch;s.owns_blocks[k]=not metadata_only or base==nil;s.next_chunks[k]=ch
 if not self.chunk_seen[k]then self.chunk_seen[k]=true;self.chunk_keys[#self.chunk_keys+1]=k end
 return ch
end
function Scheduler:_snapshot_touch(s,at)
 local cx,cy,cz=G.chunk_coords(at[1],at[2],at[3],self.size);local k=key(s.dim,cx,cy,cz)
 local ch=s.next_chunks[k]or self.chunks[k];if not ch or ch.removed then return end
 local tiles=s.touched[k]
 if not tiles then tiles={};s.touched[k]=tiles;s.touch_keys[#s.touch_keys+1]=k end
 local index=G.tile_index(at[1],at[2],at[3],self.size,self.tile);tiles[index]=true
 if s.published[k]then s.shadows[k].dirty[index]=true end
end
local function snapshot_store(self,s,ch,index,value,change)
 remember_block(ch,index,value)
 local old=ch.blocks[index];ch.blocks[index]=value;ch.count=ch.count+(value and 1 or 0)-(old and 1 or 0)
 if not change then return end
 if(old and value and old.signature==value.signature)or(not old and not value)then self.stats.noops=self.stats.noops+1;return end
 ch.removed=nil;local at=(value or old).at
 self:_snapshot_touch(s,at)
 for _,d in pairs(G.directions)do self:_snapshot_touch(s,{at[1]+d[1],at[2]+d[2],at[3]+d[3]})end
 self.stats.changes=self.stats.changes+1
end
function Scheduler:_snapshot_delta(s,op)
 if s.swapped then s.native_restart=true;return end
 local k=G.stable(op.at)
 if not s.override_seen[k]then s.override_seen[k]=true;s.override_keys[#s.override_keys+1]=k end
 s.overrides[k]={block=op.block,at=op.at}
 if s.next_chunks and not s.swapped and(op.block or self:_chunk(s.dim,op.at[1],op.at[2],op.at[3])or s.next_chunks[key(s.dim,G.chunk_coords(op.at[1],op.at[2],op.at[3],self.size))])then
  local ch=self:_snapshot_chunk(s,op.at)
  snapshot_store(self,s,ch,G.local_index(op.at[1],op.at[2],op.at[3],self.size),op.block,true)
 end
 s.native_restart=true
end
function Scheduler:_snapshot_end(id,seq)
 local s=assert(self.snapshots[id],'Unknown snapshot '..tostring(id));if s.ending then return end
 s.ending=true;s.end_seq=seq;s.session=self.session;s.generation=self.generation
 s.world_generation=self.options.snapshot_world_generation and self.options.snapshot_world_generation()or nil
 self.snapshot_tail=self.snapshot_tail+1;self.snapshot_jobs[self.snapshot_tail]=s
end
function Scheduler:_snapshot_unit(s)
 if not s.phase then
  s.phase='chunks';s.chunk_index=1;s.next_chunks={};s.shadows={};s.owns_blocks={};s.copy_chunks={};s.copy_index=1
  s.old_chunks={};s.old_seen={};s.clear_chunk=1;s.clear_index=1;s.body_index=1;s.override_index=1
  s.touched={};s.touch_keys={};s.touch_index=1;s.published={}
 end
 local copying=s.copy_chunks[s.copy_index]
 if copying then
  local index=copying.base.block_keys[copying.index]
  if index~=nil then
   copying.index=copying.index+1;local value=copying.base.blocks[index]
   local x=index;local at={copying.ch.at[1]+x%self.size,copying.ch.at[2]+(x//(self.size*self.size)),copying.ch.at[3]+(x//self.size)%self.size}
   local override=s.overrides[G.stable(at)]
   if override then value=override.block end
   snapshot_store(self,s,copying.ch,index,value,false)
  else s.copy_index=s.copy_index+1 end
  return
 end
 if s.phase=='chunks'then
  local k=snapshot_section(self,s,s.chunk_index)
  if not k then s.phase='clear'
  else
   s.chunk_index=s.chunk_index+1;local ch=self.chunks[k]
   if ch then
    if ch.dimension==s.dim and intersects_chunk(ch,s.bounds,self.size)and not s.old_seen[k]then
     s.old_seen[k]=true;s.old_chunks[#s.old_chunks+1]=ch
     self:_snapshot_chunk(s,ch.at)
     -- A new genuine resync END must wake an old invalidated revision even when
     -- its complete body has identical signatures and ordinary changes are noops.
     if ch.snapshot_invalid_revision or(ch.snapshot_barrier and self:_snapshot_invalid(ch.snapshot_barrier))then self:_snapshot_touch(s,ch.at)end
    end
   end
  end
 elseif s.phase=='clear'then
  local old=s.old_chunks[s.clear_chunk]
  if not old then s.phase='body'
  elseif old.block_keys[s.clear_index]==nil then s.clear_chunk=s.clear_chunk+1;s.clear_index=1
  else
   local index=old.block_keys[s.clear_index];s.clear_index=s.clear_index+1;local b=old.blocks[index]
   if b and s.replace and inside(b.at,s.bounds)and not s.blocks[G.stable(b.at)]and not s.overrides[G.stable(b.at)]then
    snapshot_store(self,s,s.shadows[old.key],index,nil,true)
   end
  end
 elseif s.phase=='body'then
  local k=s.block_keys[s.body_index]
  if not k then s.phase='overrides'
  else
   s.body_index=s.body_index+1;local b=s.blocks[k];local override=s.overrides[k]
   if not b and s.clears[k]and not override then
    local at=s.clears[k];local old=self:_chunk(s.dim,at[1],at[2],at[3])
    if old then local ch=self:_snapshot_chunk(s,at);snapshot_store(self,s,ch,G.local_index(at[1],at[2],at[3],self.size),nil,true)end
   elseif b and not override then
    -- Preserve normalizedStage's owned value; only unknown NULL shape values
    -- keep the original second normalization behavior.
    b=b.boxes==nil and G.normalize(b)or b
    local ch=self:_snapshot_chunk(s,b.at)
    snapshot_store(self,s,ch,G.local_index(b.at[1],b.at[2],b.at[3],self.size),b,true)
   end
  end
 elseif s.phase=='overrides'then
  local k=s.override_keys[s.override_index]
  if not k then s.phase='publish'
  else
   s.override_index=s.override_index+1;local op=s.overrides[k]
   if op.block or self:_chunk(s.dim,op.at[1],op.at[2],op.at[3])then
    local ch=self:_snapshot_chunk(s,op.at);snapshot_store(self,s,ch,G.local_index(op.at[1],op.at[2],op.at[3],self.size),op.block,true)
   end
  end
 elseif s.phase=='publish'then
  local k=s.touch_keys[s.touch_index]
  if not k then s.phase='swap'
  else
   s.touch_index=s.touch_index+1;local source=s.next_chunks[k]or self.chunks[k]
   if source and not source.removed and s.touched[k]then
    local ch=self:_snapshot_chunk(s,source.at,true)
    for index in pairs(s.touched[k])do ch.dirty[index]=true end -- At most (size/tile)^3 tile flags.
    local base=self.chunks[k];ch.revision=(base and base.revision or ch.revision)+1;ch.error=nil
    ch.snapshot_barrier=s;ch.snapshot_barrier_revision=ch.revision;ch.snapshot_invalid_revision=nil;s.published[k]=true;self:_enqueue(ch)
   end
  end
 elseif s.phase=='swap'then
  if not self:_snapshot_ready(s)then return false,true end
  -- Only affected sections/neighbor metadata have private pointers. Preserve
  -- every unrelated section and any later source delta. This whole pointer
  -- publication cannot yield; old native active handles stay owned by each clone.
  for k,ch in pairs(s.next_chunks)do self.chunks[k]=ch end
  self.native_epoch=self.native_epoch+1;s.swapped=true;s.phase='native';s.native_index=1
  self:_wake_snapshot_builds(s)
  self.native_tail=self.native_tail+1;self.native_snapshots[self.native_tail]=s
  -- Native barriers retain only identity/bounds; release full body/private maps.
  s.next_chunks=nil;s.shadows=nil;s.owns_blocks=nil;s.copy_chunks=nil;s.old_chunks=nil;s.old_seen=nil;s.blocks={};s.clears={};s.block_keys={};s.block_seen={}
  s.overrides={};s.override_keys={};s.override_seen={};s.touched=nil;s.touch_keys=nil;s.published=nil
  return true
 end
end
function Scheduler:_snapshot_invalid(s)
 if s.invalidated then return s.invalidated end
 if self.snapshots[s.id]~=s then return'snapshot_cancelled_or_replaced'end
 if s.session~=self.session or s.generation~=self.generation then return'scheduler_session_or_generation_changed'end
 return self.options.snapshot_commit_invalid and self.options.snapshot_commit_invalid(s)or nil
end
function Scheduler:_cancel_snapshot(s,reason)
 if not s.invalidated then self.stats.cancelled_snapshots=self.stats.cancelled_snapshots+1 end
 s.invalidated=reason
 if self.snapshots[s.id]==s then self.snapshots[s.id]=nil end
 self:_wake_snapshot_builds(s)
 -- No native handle is touched here. Queue items are recycled one step at a time;
 -- private clones have never run native work, while swapped sections own active.
 s.next_chunks=nil;s.shadows=nil;s.owns_blocks=nil;s.copy_chunks=nil;s.old_chunks=nil;s.old_seen=nil
 s.blocks={};s.clears={};s.block_keys={};s.block_seen={};s.overrides={};s.override_keys={};s.override_seen={}
 s.touched=nil;s.touch_keys=nil;s.published=nil;s.reducer_receipt=nil
end
function Scheduler:_snapshot_ready(s)
 if self:_snapshot_invalid(s)then return false end
 return not self.options.snapshot_commit_ready or self.options.snapshot_commit_ready(s)==true
end
function Scheduler:adopt_committed_snapshot(receipt,bounds)
 assert(receipt and receipt.committed==true and receipt.session==self.session and receipt.dim and receipt.snapshot and math.tointeger(receipt.end_seq),'Actual reducer receipt required')
 assert(bounds_ok(bounds),'Receipt coverage bounds required')
 if self.snapshots[receipt.snapshot]then return false end
 for _,c in ipairs(self.coverage)do if c.snapshot==receipt.snapshot and c.session==receipt.session and c.seq==receipt.end_seq and c.generation==self.generation then return false end end
 local s={id=receipt.snapshot,dim=receipt.dim,bounds=G.clone(bounds),source_bounds=G.clone(receipt.bounds),player=receipt.player,
  session=receipt.session,generation=self.generation,end_seq=receipt.end_seq,begin_seq=receipt.begin_seq,ending=true,swapped=true,phase='native',native_index=1,
  source='companion_reducer_receipt',reducer_receipt=receipt,world_generation=receipt.generation,blocks={},count=0}
 self.snapshots[s.id]=s;self.native_tail=self.native_tail+1;self.native_snapshots[self.native_tail]=s;return true
end
function Scheduler:_snapshot_native_unit(s)
 if not self:_snapshot_ready(s)then s.native_index=1;return false,true end
 if s.native_restart or s.native_epoch~=self.native_epoch then s.native_restart=nil;s.native_epoch=self.native_epoch;s.native_index=1 end
 local k=snapshot_section(self,s,s.native_index)
 if k then
  s.native_index=s.native_index+1;local ch=self.chunks[k]
  if ch and ch.dimension==s.dim and intersects_chunk(ch,s.bounds,self.size)then
   if ch.removed or ch.error or ch.cleanup or ch.job or next(ch.dirty)or not ch.packet or ch.packet.revision~=ch.revision or not ch.active then
    s.native_index=1;return false,true
   end
  end
 else
  self.coverage[#self.coverage+1]={dim=s.dim,bounds=s.bounds,session=s.session,generation=s.generation,
   snapshot=s.id,player=s.player,seq=s.end_seq,source=s.source,world_generation=s.world_generation}
  self.snapshots[s.id]=nil;return true
 end
 return false
end
local function selected(self,life)return not self.options.view_player or not life.player or life.player==self.options.view_player end
-- v2 ops and lifecycle are preferred; legacy set/clear is still accepted. A complete
-- snapshot is reconciled only at end. Deltas received while scanning are replayed last.
local function prepare_operations(row,checkpoint)
 local dim=row.dim or row.dimension or'minecraft:overworld'
 -- The fused walk still independently copies and visits every current field.
 -- Exact matching row-local subtrees reuse only OUR previously computed encoding;
 -- producer signatures, palette/template identity and cross-row values are unused.
 local memo={numbers={},strings={},fields={}}
 local ops={};local source=row.ops
 if source then
  for _,op in ipairs(source)do
   if checkpoint then checkpoint()end
   local kind=op.op or op.kind or(op.id and'set')or'clear'
   if kind=='upsert'then kind='set'end
   if kind=='remove'then kind='clear'end
   assert(kind=='set'or kind=='clear','Unknown block operation '..tostring(kind))
   assert(type(op.at)=='table'and #op.at==3,'Operation at required')
   for _,n in ipairs(op.at)do assert(math.tointeger(n),'Integral operation at')end
   local block=kind=='set'and G.normalize(op,checkpoint,memo)or nil
   ops[#ops+1]={kind=kind,at=op.at,block=block,snapshot=op.snapshot,key=op.snapshot and G.stable(op.at,checkpoint,memo)or nil}
  end
 else
  local by={};for _,b in ipairs(row.geometry or{})do by[G.stable(b.at,checkpoint)]=b;if checkpoint then checkpoint()end end
  for _,kind in ipairs({'clear','set'})do local values=row[kind]or{};assert(#values%3==0,'Legacy coordinate triples')
   for i=1,#values,3 do if checkpoint then checkpoint()end;local at={values[i],values[i+1],values[i+2]}
    for _,n in ipairs(at)do assert(math.tointeger(n),'Integral legacy at')end
    -- A set without exact geometry is explicitly incomplete; never a free cube.
    local b=kind=='set'and G.normalize(by[G.stable(at)]or{at=at,id='palcraft:unknown',state='',incomplete=true},checkpoint,memo)or nil
    ops[#ops+1]={kind=kind,at=at,block=b}
   end
  end
 end
 return dim,ops
end
local function validate_operations(self,row,dim,ops,new_session,checkpoint)
 -- Validate the complete incoming operation set before changing blocks or snapshots.
 -- BODY rows normally reference one stage. Read only their actual IDs;
 -- unrelated stages cannot affect this row's scope/count validation. A false
 -- entry remembers a CANCEL/missing stage so a later op cannot revive it.
 local virtual={}
 local function stage(id)
  local value=virtual[id]
  if value==nil then
   local source=not new_session and self.snapshots[id]
   value=source and not source.ending and{dim=source.dim,bounds=source.bounds,blocks=source.blocks,count=source.count,changed={}}or false
   virtual[id]=value
  end
  return value
 end
 for _,life in ipairs(row.lifecycle or{})do if checkpoint then checkpoint()end;if selected(self,life)then
  local kind=life.op or life.kind or life.t or life.event
  if kind=='snapshot_begin'then
   assert(life.snapshot and bounds_ok(life.bounds),'Snapshot id and exclusive bounds required')
   virtual[life.snapshot]={dim=life.dim or dim,bounds=life.bounds,blocks={},count=0,changed={}}
  elseif kind=='snapshot_cancel'then virtual[life.snapshot]=false
  elseif kind=='chunk_unload'then
   assert(type(life.at)=='table'and #life.at==2 and math.tointeger(life.at[1])and math.tointeger(life.at[2]),'Integral chunk unload coordinates required')
  end
 end end
 for _,op in ipairs(ops)do if checkpoint then checkpoint()end;local s=op.snapshot and stage(op.snapshot)
 if s then
  assert(s.dim==dim and inside(op.at,s.bounds),'Snapshot operation outside scope')
  local k=op.key;local existed=s.changed[k];if existed==nil then existed=s.blocks[k]~=nil end
  local exists=op.block~=nil;s.count=s.count+(exists and 1 or 0)-(existed and 1 or 0);s.changed[k]=exists
  assert(s.count<=(self.options.max_snapshot_blocks or 262144),'Snapshot capacity exceeded; request resync')
 end end
end
local function ingest_prepared(self,row,dim,ops)
 assert(type(row)=='table','World row required')
 local new_session=row.session and self.session and row.session~=self.session
 if row.seq then
  assert(math.tointeger(row.seq),'Integral event seq required')
  if not new_session and row.seq<=self.last_seq then self.stats.stale_rows=self.stats.stale_rows+1;return false,'stale' end
 end
 if not ops then dim,ops=prepare_operations(row)end
 validate_operations(self,row,dim,ops,new_session)
 if new_session then self:reset(row.session,false,self.options.context_alive and self.options.context_alive()or false)
 elseif row.session and not self.session then self.session=row.session end
 for _,life in ipairs(row.lifecycle or{})do if selected(self,life)then
  local kind=life.op or life.kind or life.t or life.event
  if kind=='snapshot_begin'then
   local previous=self.snapshots[life.snapshot]
   if previous then self:_wake_snapshot_builds(previous)end
   self.snapshots[life.snapshot]={id=life.snapshot,dim=life.dim or dim,bounds=G.clone(life.bounds),source_bounds=G.clone(life.source_bounds or life.bounds),
    player=life.player,at=G.clone(life.at),begin_seq=row.seq,replace=life.replace~=false,blocks={},clears={},block_keys={},block_seen={},count=0,overrides={},override_keys={},override_seen={}}
  elseif kind=='snapshot_cancel'then
   local stage=self.snapshots[life.snapshot]
   local accepted=stage and stage.ending and self.options.snapshot_cancel_accepted and self.options.snapshot_cancel_accepted(stage)==true
   local committed=stage and stage.ending and self.options.snapshot_commit_ready and self:_snapshot_ready(stage)
   if not stage or(not stage.swapped and not accepted and not committed)then
    self.snapshots[life.snapshot]=nil;if stage then self:_wake_snapshot_builds(stage)end
   end
  elseif kind=='chunk_unload'then self:unload(life.dim or dim,life.at[1],nil,life.at[2])
  elseif kind=='world_unload'then
   local chs={};for _,ch in pairs(self.chunks)do if ch.dimension==(life.dim or dim)then chs[#chs+1]=ch end end
   for _,ch in ipairs(chs)do self:unload(ch.dimension,ch.coords[1],ch.coords[2],ch.coords[3])end
  elseif kind=='resync_required'then
   for i=#self.coverage,1,-1 do if self.coverage[i].dim==(life.dim or dim)then table.remove(self.coverage,i)end end
  end
 end end
 local touched={}
 for _,op in ipairs(ops)do
  if op.snapshot then
   local s=self.snapshots[op.snapshot]
   if s and not s.ending then
    assert(s.dim==dim and inside(op.at,s.bounds),'Snapshot operation outside scope')
    local k=op.key
    if not s.block_seen[k]then s.block_seen[k]=true;s.block_keys[#s.block_keys+1]=k end
    s.count=s.count+(op.block and 1 or 0)-(s.blocks[k]and 1 or 0)
    s.blocks[k]=op.block;s.clears[k]=not op.block and op.at or nil
   end
  else
   self:_change(dim,op.at,op.block,touched)
   for _,s in pairs(self.snapshots)do
    if s.dim==dim and inside(op.at,s.bounds)then self:_snapshot_delta(s,op)
    elseif s.next_chunks and not s.swapped then
     local ch=self:_chunk(dim,op.at[1],op.at[2],op.at[3])
     if ch then
      local shadow=s.shadows[ch.key]
      if shadow and s.owns_blocks[ch.key]then
       snapshot_store(self,s,shadow,G.local_index(op.at[1],op.at[2],op.at[3],self.size),op.block,true)
      end
     end
    end
   end
  end
 end
 self:_publish(touched)
 for _,life in ipairs(row.lifecycle or{})do if selected(self,life)and(life.op or life.kind or life.t or life.event)=='snapshot_end'and self.snapshots[life.snapshot]then
  self:_snapshot_end(life.snapshot,row.seq or self.last_seq)
 end end
 if row.seq then self.last_seq=row.seq end;return true
end
-- The closure owns values normalized in this module, never a producer's
-- signature or a row field. Preparation may yield; applying a whole validated row
-- uses the original mutation/END path. No native work occurs during preparation.
function Scheduler:prepare_ingest(row,checkpoint)
 assert(type(row)=='table','World row required')
 local generation,session,seq=self.generation,self.session,self.last_seq
 local dim,ops
 if row.seq then assert(math.tointeger(row.seq),'Integral event seq required')end
 local new_session=row.session and session and row.session~=session
 local stale=row.seq and not new_session and row.seq<=seq
 if not stale then
  dim,ops=prepare_operations(row,checkpoint);validate_operations(self,row,dim,ops,new_session,checkpoint)
 end
 local used=false
 return function(check_only)
  assert(not used,'Prepared row already consumed')
  assert(self.generation==generation and self.session==session and self.last_seq==seq,'Prepared row scheduler fence changed')
  if check_only then if not stale then validate_operations(self,row,dim,ops,new_session)end;return true end
  used=true;return ingest_prepared(self,row,dim,ops)
 end
end
function Scheduler:ingest(row)return ingest_prepared(self,row)end
function Scheduler:_new_job(ch)
 local previous=ch.tiles;local tiles={};for k,v in pairs(previous)do tiles[k]=v end
 local revision=ch.revision;local dirty=G.sorted_keys(ch.dirty);local opts={}
 for k,v in pairs(self.options)do opts[k]=v end;opts.chunk_size=self.size;opts.tile_size=self.tile
 local job={revision=revision,generation=self.generation,prepared=empty_handles(),phase='build'}
 job.co=coroutine.create(function()
  for _,index in ipairs(dirty)do
   tiles[index]=G.build_tile(opts,ch,index,function(...)return self:get(...)end);self.stats.tiles_built=self.stats.tiles_built+1
   coroutine.yield('tile_build') -- Bound sparse/empty scans to one tile per resume.
  end
  return G.assemble(opts,ch,tiles,previous),tiles
 end);ch.job=job;return job
end
function Scheduler:_requirements(packet)
 local cap=self.adapter.capabilities or{};local r=packet.requirements
 for _,name in ipairs({'atomic_commit','fluids','dynamic','fallbacks','tint','animation','lighting'})do
  if r[name]and not cap[name]then return false,'unsupported_'..name end
 end
 for _,fluid in ipairs(packet.fluids)do
  if fluid.visual_pages~=true then return false,'unsupported_fluid_visual_pages'end
 end
 if r.collision_compound and not(cap.collision_compound or cap.compound_collision)then return false,'unsupported_collision_compound'end
 for mode in pairs(r.alpha_modes)do if not(cap.alpha_modes and cap.alpha_modes[mode]or cap[mode])then return false,'unsupported_alpha_'..mode end end
 return true
end
function Scheduler:_context()return type(self.options.context)=='function'and self.options.context()or self.options.context end
function Scheduler:_origin(ch)
 ch.region_id=nil
 local found
 for _,region in pairs(self.regions)do if region.refs>0 and region.dim==ch.dimension then
  local anchor=region.mapping.mc_anchor;local radius=(region.mapping.page_size or 256)/2
  if ch.at[1]<anchor[1]+radius and ch.at[1]+self.size>anchor[1]-radius and ch.at[3]<anchor[3]+radius and ch.at[3]+self.size>anchor[3]-radius then
   assert(not found or G.stable(found.mapping.origin)==G.stable(region.mapping.origin),'Overlapping region mappings')
   found=region
  end
 end end
 if found then
  ch.region_id=found.id
  local origin=G.clone(found.mapping.origin);origin.y_origin=found.mapping.y_origin or 64;return origin
 end
 local mapped=(self.options.origins or{})[ch.dimension]
 if mapped then return mapped end
 assert(ch.dimension=='minecraft:overworld','Explicit dimension/region mapping required: '..ch.dimension)
 return self.options.origin or{X=0,Y=0,Z=0}
end
function Scheduler:_fence(ch)
 local region=ch.region_id and self.regions[ch.region_id]
 return{world_session=tostring(self.session or'legacy-journal'),dim=ch.dimension,
  view=region and region.native_view or 0,mapping=region and tostring(region.id)or('legacy-origin:'..G.stable(self:_origin(ch)))}
end
function Scheduler:_step(ch,deadline)
 if ch.cleanup then self:_discard({prepared=ch.cleanup});ch.cleanup=nil end
 local job=ch.job
 if job and(job.revision~=ch.revision or job.generation~=self.generation)then
  self:_discard(job);ch.job=nil;job=nil;self.stats.cancelled_jobs=self.stats.cancelled_jobs+1
 end
 if ch.removed then
  if ch.active then self.adapter.unload(ch.active);self.stats.native_calls=self.stats.native_calls+1 end
  self.chunks[ch.key]=nil;ch.active=nil;self.stats.unloads=self.stats.unloads+1;return false
 end
 local barrier=ch.snapshot_barrier;local invalid=barrier and self:_snapshot_invalid(barrier)
 if invalid then
  self:_cancel_snapshot(barrier,invalid)
  local revision=ch.snapshot_barrier_revision or ch.revision
  ch.snapshot_barrier=nil;ch.snapshot_barrier_revision=nil
  if ch.revision<=revision then
   -- Park this invalid END revision without replacing its true old active scene.
   -- A later source delta or valid END publication increments revision and wakes it.
   ch.snapshot_invalid_revision=revision;self:_discard(job);ch.job=nil;return false
  end
 end
 if ch.snapshot_invalid_revision and ch.revision<=ch.snapshot_invalid_revision then self:_discard(job);ch.job=nil;return false end
 ch.snapshot_invalid_revision=nil
 if ch.error then return false end
 if not job and next(ch.dirty)==nil then return false end
 if not job or job.phase=='build'then
  -- An open BODY or unpublished END will replace this section's source (or
  -- its face neighbor). Readiness already waits for it. Keep the actual old
  -- scene and spend work on snapshot consumption before building a revision
  -- that would be discarded at that END's logical publication.
  for _,s in pairs(self.snapshots)do
   if not s.swapped and not s.invalidated and s.dim==ch.dimension and intersects_chunk(ch,s.bounds,self.size,1)then
    -- BODY/END ingestion is the only work that can clear this barrier. Keep
    -- the current job/scene and wake its real section when that stage swaps
    -- or leaves, rather than cycling it through this frame's native budget.
    s.waiting_builds=s.waiting_builds or{};s.waiting_builds[ch.key]=true;return false
   end
  end
 end
 if not job then job=self:_new_job(ch)end
 if job.phase=='build'then
  local ok,value,tiles=coroutine.resume(job.co);assert(ok,value)
  job.last_yield=coroutine.status(job.co)=='dead'and'assembled'or tostring(value)
  if coroutine.status(job.co)=='dead'then
   job.packet=value;job.tiles=tiles
   local supported,why=self:_requirements(value);assert(supported,why)
   self:_origin(ch);job.fence=self:_fence(ch);job.packet.fence=G.clone(job.fence);job.packet.world_session=self.session
   job.phase='visual';job.index=1
  end
 elseif job.phase=='visual'then
  local page=job.packet.visual_pages[job.index]
  if not page then job.phase='collision';job.index=1
  else
   page.dimension=ch.dimension;page.generation=self.generation
   page.fence=G.clone(job.fence)
   job.prepared.visual[#job.prepared.visual+1]=assert(self.adapter.prepare(self:_context(),self:_origin(ch),page),'Visual prepare returned no handle')
   self.stats.prepared_pages=self.stats.prepared_pages+1;self.stats.native_calls=self.stats.native_calls+1;job.index=job.index+1
  end
 elseif job.phase=='collision'then
  local page=job.packet.collision_pages[job.index]
  if not page then job.phase='special';job.index=1
  else
   page.dimension=ch.dimension;page.generation=self.generation
   page.fence=G.clone(job.fence)
   job.prepared.collision[#job.prepared.collision+1]=assert(self.adapter.prepare_collision(self:_context(),self:_origin(ch),page),'Collision prepare returned no handle')
   self.stats.prepared_pages=self.stats.prepared_pages+1;self.stats.native_calls=self.stats.native_calls+1;job.index=job.index+1
  end
 elseif job.phase=='special'then
  -- Exact fluid surfaces are already prepared in visual_pages and commit with
  -- that same native transaction. Their requirements remain checked above.
  local types={'dynamic','fallbacks'};local which=types[job.special_kind or 1]
  if not which then job.phase='commit'
  else local value=job.packet[which][job.index]
   if not value then job.special_kind=(job.special_kind or 1)+1;job.index=1
   else
    job.prepared.special[#job.prepared.special+1]=assert(self.adapter.prepare_special(self:_context(),self:_origin(ch),which,value,job.packet),'Special prepare returned no handle')
    self.stats.prepared_pages=self.stats.prepared_pages+1;self.stats.native_calls=self.stats.native_calls+1;job.index=job.index+1
   end
  end
 elseif job.phase=='commit'then
  if ch.snapshot_barrier and not self:_snapshot_ready(ch.snapshot_barrier)then return true end
  -- Lua callbacks are serialized on the game thread. The adapter MUST apply all
  -- pages (including colliders/fluid/dynamic handles) together, or leave old active.
  job.packet.region_id=ch.region_id
  ch.active=self.adapter.commit(job.prepared,ch.active,job.packet)or job.prepared
  self.stats.native_calls=self.stats.native_calls+1;self.stats.commits=self.stats.commits+1
  ch.packet=job.packet;ch.tiles=job.tiles;ch.dirty={};ch.job=nil;ch.snapshot_barrier=nil;ch.snapshot_barrier_revision=nil;return false
 end
 return true
end
function Scheduler:_tick_chunk(budget_ms,deadline)
  local queued=self.queue[self.head];self.queue[self.head]=nil;self.head=self.head+1;queued.queued=nil
  local ch=self.chunks[queued.key];if not ch then return end;ch.queued=nil
  local phase=step_phase(ch);local before=ch.job
  local yield_before=before and before.last_yield or nil
  local page_index=before and before.index or nil
  local started=self.clock()
  local ok,again=pcall(self._step,self,ch,deadline)
  local elapsed_step=(self.clock()-started)*1000
  local timing=self.stats.step_timing;local sample=timing.phases[phase]
  if not sample then sample={calls=0,sum_ms=0,max_ms=0};timing.phases[phase]=sample end
  sample.calls=sample.calls+1;sample.sum_ms=sample.sum_ms+elapsed_step;sample.max_ms=math.max(sample.max_ms,elapsed_step)
  if not timing.peak or elapsed_step>timing.peak.elapsed_ms then
   local packet=before and before.packet;local visual=packet and page_index and packet.visual_pages[page_index]
   local collision=packet and page_index and packet.collision_pages[page_index]
   timing.peak={phase=phase,elapsed_ms=elapsed_step,budget_ms=budget_ms,dimension=ch.dimension,at=G.clone(ch.at),
    revision=ch.revision,generation=self.generation,page_index=page_index,yield_before=yield_before,
    yield_after=ch.job and ch.job.last_yield or nil,ok=ok,
    page_vertices=phase=='visual_prepare'and visual and visual.vertices or nil,
    page_indices=phase=='visual_prepare'and visual and visual.indices or nil,
    page_boxes=phase=='collision_prepare'and collision and #collision.boxes or nil,
    chunk_blocks=ch.count,prepared_visual=before and #before.prepared.visual or nil,
    prepared_collision=before and #before.prepared.collision or nil,
    origin='one Scheduler._step boundary; prepare includes material/wire/native/result, not a DLL attribution'}
  end
  if not ok then
   local failed_job=ch.job
   local cleanup_ok,cleanup_error=pcall(self._discard,self,ch.job)
   if not cleanup_ok and failed_job then ch.cleanup=failed_job.prepared end
   ch.job=nil;ch.error=tostring(again);self.errors[ch.key]=ch.error
   if not cleanup_ok then ch.error=ch.error..'; cleanup: '..tostring(cleanup_error);self.errors[ch.key]=ch.error end
  elseif again then self:_enqueue(ch)end
end
local function snapshot_pending(self)
 return(self.snapshot_tail-self.snapshot_head+1)+(self.native_tail-self.native_head+1)
end
function Scheduler:tick(budget_ms,max_steps)
 budget_ms=budget_ms or self.options.frame_budget_ms or 2;max_steps=max_steps or self.options.frame_steps or 128
 assert(budget_ms>=0 and max_steps>=0,'Nonnegative frame budget')
 local start=self.clock();local deadline=start+budget_ms/1000;local steps=0
 while steps<max_steps and self.clock()<deadline do
  local stage=self.snapshot_jobs[self.snapshot_head]
  local native=self.native_snapshots[self.native_head]
  local invalid_stage=stage and self:_snapshot_invalid(stage)
  local invalid_native=native and self:_snapshot_invalid(native)
  local plan_active=stage and stage.phase~=nil and not stage.swapped
  if invalid_stage then
   self:_cancel_snapshot(stage,invalid_stage);self.snapshot_jobs[self.snapshot_head]=nil;self.snapshot_head=self.snapshot_head+1;self.work_turn='native'
  elseif invalid_native then
   self:_cancel_snapshot(native,invalid_native);self.native_snapshots[self.native_head]=nil;self.native_head=self.native_head+1;self.work_turn='snapshot'
  elseif not plan_active and self.head<=self.tail and(self.work_turn=='native'or not stage and self.work_turn~='proof')then
   self:_tick_chunk(budget_ms,deadline);self.work_turn='proof'
  elseif not plan_active and native and(self.work_turn=='proof'or not stage and self.head>self.tail)then
   local finished,blocked
   if self.snapshots[native.id]~=native or native.session~=self.session or native.generation~=self.generation then finished=true
   else
    for _=1,(self.options.snapshot_cells_per_step or 32)do
     if self.clock()>=deadline then break end
     finished,blocked=self:_snapshot_native_unit(native);if finished or blocked then break end
    end
   end
   if finished then self.native_snapshots[self.native_head]=nil;self.native_head=self.native_head+1 end
   self.work_turn='snapshot'
   -- A failed proof check has changed nothing. Give real chunk/END work its
   -- next turn instead of scanning the same dirty section32 times. If neither
   -- queue can progress here, return to the original World/reader pipeline.
   if blocked and not stage and self.head>self.tail then steps=steps+1;break end
  elseif stage then
   local finished,blocked;local started=self.clock();local phase='snapshot_'..tostring(stage.phase or'begin')
   local ok,why=pcall(function()
    if self.snapshots[stage.id]~=stage or stage.session~=self.session or stage.generation~=self.generation then finished=true;return end
    for _=1,(self.options.snapshot_cells_per_step or 32)do
     if self.clock()>=deadline then break end
     finished,blocked=self:_snapshot_unit(stage);if finished or blocked then break end
    end
   end)
   local elapsed_step=(self.clock()-started)*1000;local timing=self.stats.step_timing
   local sample=timing.phases[phase]or{calls=0,sum_ms=0,max_ms=0};timing.phases[phase]=sample
   sample.calls=sample.calls+1;sample.sum_ms=sample.sum_ms+elapsed_step;sample.max_ms=math.max(sample.max_ms,elapsed_step)
   if not timing.peak or elapsed_step>timing.peak.elapsed_ms then
    timing.peak={phase=phase,elapsed_ms=elapsed_step,budget_ms=budget_ms,dimension=stage.dim,bounds=G.clone(stage.bounds),
     snapshot=stage.id,source_seq=stage.end_seq,generation=stage.generation,ok=ok,origin='bounded snapshot commit cursor on the original Scheduler.tick'}
   end
   if not ok then stage.error=tostring(why);self.errors['snapshot:'..stage.id]=stage.error;finished=true end
   if finished then self.snapshot_jobs[self.snapshot_head]=nil;self.snapshot_head=self.snapshot_head+1;self.work_turn='native'
   else self.work_turn='snapshot'end
   if blocked then steps=steps+1;break end
  elseif self.head<=self.tail then self:_tick_chunk(budget_ms,deadline);self.work_turn='proof'
  else break end
  steps=steps+1
 end
 if self.head>self.tail then self.queue={};self.head=1;self.tail=0 end
 if self.snapshot_head>self.snapshot_tail then self.snapshot_jobs={};self.snapshot_head=1;self.snapshot_tail=0 end
 if self.native_head>self.native_tail then self.native_snapshots={};self.native_head=1;self.native_tail=0 end
 local elapsed=(self.clock()-start)*1000;self.stats.max_tick_ms=math.max(self.stats.max_tick_ms,elapsed)
 if elapsed>budget_ms then self.stats.budget_overruns=self.stats.budget_overruns+1 end
 return{steps=steps,elapsed_ms=elapsed,pending=self.tail-self.head+1+snapshot_pending(self),errors=count(self.errors)}
end
function Scheduler:invalidate_material(dim,at)
 local touched={};self:_touch(dim,at[1],at[2],at[3],touched)
 self:_publish(touched);return next(touched)~=nil
end
function Scheduler:retry()
 self.errors={};for _,ch in pairs(self.chunks)do if ch.error then ch.error=nil;ch.job=nil;self:_enqueue(ch)end end
end
function Scheduler:status()
 local blocks,sections,dirty,active=0,0,0,0
 for _,ch in pairs(self.chunks)do blocks=blocks+ch.count;sections=sections+1;dirty=dirty+count(ch.dirty);if ch.active then active=active+1 end end
 return{version=M.version,session=self.session,generation=self.generation,last_seq=self.last_seq,
  blocks=blocks,sections=sections,active_sections=active,dirty_tiles=dirty,pending=self.tail-self.head+1+snapshot_pending(self),
  pending_snapshots=count(self.snapshots),errors=G.clone(self.errors),stats=G.clone(self.stats)}
end
local function overlaps(a,b)return a[1]<b[4]and a[4]>b[1]and a[2]<b[5]and a[5]>b[2]and a[3]<b[6]and a[6]>b[3]end
local function section_bounds(ch,size)return{ch.at[1],ch.at[2],ch.at[3],ch.at[1]+size,ch.at[2]+size,ch.at[3]+size}end
local function coverage_complete(self,ticket)
 local bounds=ticket.required_bounds;local covers,cuts={},{bounds[1],bounds[4]}
 for _,c in ipairs(self.coverage)do if c.dim==ticket.dim and c.session==ticket.world_session and c.generation==ticket.generation
  and(not self.options.snapshot_coverage_valid or self.options.snapshot_coverage_valid(c)==true)
  and(not c.player or not ticket.player or c.player==ticket.player)and overlaps(bounds,c.bounds)then
  covers[#covers+1]=c.bounds
  for _,x in ipairs({c.bounds[1],c.bounds[4]})do if x>bounds[1]and x<bounds[4]then cuts[#cuts+1]=x end end
 end end
 if #covers==0 then return false end;table.sort(cuts)
 for i=1,#cuts-1 do if cuts[i]<cuts[i+1]then
  local x=(cuts[i]+cuts[i+1])*.5;local rects={}
  for _,b in ipairs(covers)do if b[1]<=x and b[4]>=x then rects[#rects+1]={b[2],b[3],b[5],b[6]}end end
  if not G.covered({{bounds[2],bounds[3],bounds[5],bounds[6]}},rects)then return false end
 end end
 return true
end
function Scheduler:prepare_view(request)
 assert(request and type(request.dim)=='string'and request.world_session and request.view,'View dim/session/id required')
 assert(bounds_ok(request.required_bounds),'Explicit required_bounds (exclusive max) required')
 local mapping=assert(request.mapping,'Dimension/region mapping required');local origin=assert(mapping.origin,'Mapping origin required')
 assert(mapping.region_id and mapping.mc_anchor and #mapping.mc_anchor==3,'Mapping region_id and mc_anchor required')
 assert(not mapping.world_session or mapping.world_session==request.world_session,'Mapping world_session mismatch')
 assert(not mapping.dim or mapping.dim==request.dim,'Mapping dimension mismatch')
 assert(not mapping.scale or mapping.scale==100,'Native geometry requires scale=100')
 for _,k in ipairs({'X','Y','Z'})do assert(type(origin[k])=='number'and origin[k]==origin[k]and math.abs(origin[k])<math.huge,'Finite origin '..k..' required')end
 if self.session then assert(request.world_session==self.session,'View world_session mismatch')else self.session=request.world_session end
 local region=self.regions[mapping.region_id]
 local radius=(mapping.page_size or 256)/2;local b=request.required_bounds;local a=mapping.mc_anchor
 assert(b[1]>=a[1]-radius and b[4]<=a[1]+radius and b[3]>=a[3]-radius and b[6]<=a[3]+radius,'Required bounds outside region page')
 if region then assert(region.dim==request.dim and G.stable(region.mapping)==G.stable(mapping),'Region mapping changed before last release')
 else
  local occupied=0;for _,r in pairs(self.regions)do if r.refs>0 then occupied=occupied+1 end end
  assert(occupied<(self.options.max_regions or 4),'Region capacity exhausted')
  local radius=(mapping.page_size or 256)/2
  for _,r in pairs(self.regions)do if r.refs>0 and r.dim==request.dim then
   local a=r.mapping.mc_anchor
   assert(math.abs(a[1]-mapping.mc_anchor[1])>=radius+(r.mapping.page_size or 256)/2 or math.abs(a[3]-mapping.mc_anchor[3])>=radius+(r.mapping.page_size or 256)/2,'Overlapping Minecraft page regions')
  end end
  region={id=mapping.region_id,dim=request.dim,mapping=G.clone(mapping),refs=0,native_view=math.tointeger(request.view)or(self.view_counter+1)};self.regions[region.id]=region
 end
 region.refs=region.refs+1
 self.view_counter=self.view_counter+1
 local ticket={id=tostring(request.view)..':'..self.generation..':'..self.view_counter,player=request.player,view=request.view,
  world_session=request.world_session,dim=request.dim,generation=self.generation,mapping=G.clone(mapping),
  region_id=region.id,mode=request.mode or'client',required_bounds=G.clone(request.required_bounds),
  session_generation=request.session_generation,
  visual=request.mode~='server'and request.visual~=false and self.options.visuals~=false,collision=request.collision~=false}
 self.views[ticket.id]=ticket
 -- Native failures due solely to a missing mapping become retryable now.
 for _,ch in pairs(self.chunks)do if ch.dimension==ticket.dim and overlaps(section_bounds(ch,self.size),ticket.required_bounds)then
  if ch.error then ch.error=nil;ch.job=nil;self.errors[ch.key]=nil end
  if ch.packet and ch.region_id~=ticket.region_id then
   for _,block in pairs(ch.blocks)do ch.dirty[G.tile_index(block.at[1],block.at[2],block.at[3],self.size,self.tile)]=true end
   ch.revision=ch.revision+1
  end
  self:_enqueue(ch)
 end end
 return ticket
end
function Scheduler:readiness(ticket)
 local result={ready=false,world_session=ticket.world_session,dim=ticket.dim,view=ticket.view,region_id=ticket.region_id,generation=ticket.generation,
  renderer_generation=self.generation,session_generation=ticket.session_generation,visual_committed=false,collision_committed=false,
  coverage_complete=false,snapshots_pending=0,visual_pending=0,collision_pending=0,errors={},revision=0}
 if self.views[ticket.id]~=ticket or ticket.released or ticket.generation~=self.generation or ticket.world_session~=self.session then result.errors[1]='stale_view';return result end
 result.coverage_complete=coverage_complete(self,ticket)
 local region=self.regions[ticket.region_id];result.fence=region and{world_session=ticket.world_session,dim=ticket.dim,view=region.native_view,mapping=tostring(region.id)}or nil
 for _,s in pairs(self.snapshots)do if s.dim==ticket.dim and overlaps(s.bounds,ticket.required_bounds)then result.snapshots_pending=result.snapshots_pending+1 end end
 local cap=self.adapter.capabilities or{}
 result.acceptance={visual_verified=cap.visual_verified==true,collision_verified=cap.collision_verified==true}
 for _,ch in pairs(self.chunks)do if ch.dimension==ticket.dim and overlaps(section_bounds(ch,self.size),ticket.required_bounds)then
  result.revision=math.max(result.revision,ch.revision)
  if ch.error then result.errors[#result.errors+1]=ch.key..': '..ch.error end
  local ready=not ch.removed and ch.packet and ch.packet.revision==ch.revision and ch.active~=nil and next(ch.dirty)==nil and not ch.job and(ch.count==0 or ch.packet.region_id==ticket.region_id)
  if not ready then
   if ticket.visual then result.visual_pending=result.visual_pending+1 end
   if ticket.collision then result.collision_pending=result.collision_pending+1 end
   -- Real task state in the existing proof; bounded and never used as readiness.
   result.pending_sections=result.pending_sections or{}
   if #result.pending_sections<4 then
    local job=ch.job
    result.pending_sections[#result.pending_sections+1]={at=G.clone(ch.at),revision=ch.revision,
     job_revision=job and job.revision,packet_revision=ch.packet and ch.packet.revision,
     phase=(job or ch.cleanup or ch.removed)and step_phase(ch)or(next(ch.dirty)and'build_init'or'no_job'),
     last_yield=job and job.last_yield,queued=ch.queued==true,dirty_tiles=count(ch.dirty),
     active=ch.active~=nil,packet_region_id=ch.packet and ch.packet.region_id,
     prepared_visual=job and #job.prepared.visual,prepared_collision=job and #job.prepared.collision}
   else result.pending_sections_truncated=(result.pending_sections_truncated or 0)+1 end
  end
 end end
 result.ready=result.coverage_complete and result.snapshots_pending==0 and result.visual_pending==0 and result.collision_pending==0 and #result.errors==0
 result.covered_bounds=result.coverage_complete and G.clone(ticket.required_bounds)or nil
 result.collision_committed=result.coverage_complete and result.snapshots_pending==0 and result.collision_pending==0 and #result.errors==0
 result.visual_committed=not ticket.visual or(result.coverage_complete and result.snapshots_pending==0 and result.visual_pending==0 and #result.errors==0)
 result.accepted=result.ready and(not ticket.visual or cap.visual_verified==true)and(not ticket.collision or cap.collision_verified==true)
 result.renderer_generation=self.generation;result.session_generation=ticket.session_generation
 return result
end
function Scheduler:activate(ticket)
 local ready=self:readiness(ticket);assert(ready.ready,'View not ready: '..G.stable(ready))
 if self.adapter.activate_view then self.adapter.activate_view(ticket)end
 local previous=self.active_view;self.active_view=ticket;ticket.active=true;return previous
end
function Scheduler:release(ticket)
 assert(self.views[ticket.id]==ticket and ticket.generation==self.generation and ticket.world_session==self.session,'Stale view release')
 ticket.released=true;ticket.active=false;if self.active_view==ticket then self.active_view=nil end
 local region=self.regions[ticket.region_id];region.refs=region.refs-1
 if region.refs==0 then self.regions[ticket.region_id]=nil end
 local unload={}
 for _,ch in pairs(self.chunks)do if ch.dimension==ticket.dim and overlaps(section_bounds(ch,self.size),ticket.required_bounds)then
  local retained=false
  for _,other in pairs(self.views)do if not other.released and other.dim==ch.dimension and overlaps(section_bounds(ch,self.size),other.required_bounds)then retained=true;break end end
  if not retained then unload[#unload+1]=ch end
 end end
 for _,ch in ipairs(unload)do self:unload(ch.dimension,ch.coords[1],ch.coords[2],ch.coords[3])end
 return true
end
return M
