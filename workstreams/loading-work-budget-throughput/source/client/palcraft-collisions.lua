-- Shared lab companion: MC is authoritative; Unreal owns rendering and physics.
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local Paths=dofile(dir..'runtime/paths.lua');local client=Paths.role(dir)=='client'
assert(client or Paths.role(dir)=='server','Use the configured client or BridgeLab installation')
local J=dofile(dir..'json.lua');local JOURNAL=Paths.journal
local SHARED=Paths.bridge
local ROOT=client and SHARED or JOURNAL
local minecraft_renderer=false
local models
if client then local f=io.open(dir..'models.lua','rb');if f then f:close();models=dofile(dir..'models.lua')end end
local EVENT_PATH=JOURNAL..'palcraft-events.ndjson'
local settings=io.open(SHARED..'world-backend.json','rb');if settings then local v=J.decode(settings:read('*a'));settings:close();if v.journal then EVENT_PATH=v.journal end end
local O={X=-308099.9282280116,Y=187800.81696803804,Z=3480.330899345611}
local origin=io.open(SHARED..'world-origin.json','rb');if origin then O=J.decode(origin:read('*a'));origin:close()end
local FULL={{0,0,0,1,1,1}}
local M={items={},actors={},queue={},queued={},queue_head=1,offset=0,pending='',running=true,changes=0,origin=O}
-- Optional developer aggregates; never a per-op log or a scheduling clock.
local aggregate_timing
if client and os.getenv('PALCRAFT_RESOURCE_TIMING')=='aggregate'then
 aggregate_timing={buckets={}}
 function aggregate_timing.start()return os.clock()end
 function aggregate_timing.finish(name,started)
  local ms=(os.clock()-started)*1000
  local b=aggregate_timing.buckets[name]
  if not b then b={count=0,sum_ms=0,max_ms=0};aggregate_timing.buckets[name]=b end
  b.count=b.count+1;b.sum_ms=b.sum_ms+ms;b.max_ms=math.max(b.max_ms,ms)
 end
 M.resource_timing=aggregate_timing
end
local function timing_start()return aggregate_timing and aggregate_timing.start()end
local function timing_finish(name,started)if started then aggregate_timing.finish(name,started)end end
local function timing_snapshot()
 local result={clock='os.clock (same runtime CRT)',unit='ms',buckets={}}
 for name,b in pairs(aggregate_timing.buckets)do result.buckets[name]={count=b.count,sum_ms=b.sum_ms,max_ms=b.max_ms}end
 return result
end
local accepted_view_session,accepted_view_rows,accepted_view_count=nil,{},0
local function clear_accepted_views()accepted_view_session=nil;accepted_view_rows={};accepted_view_count=0 end
function M.current_player_view_rows()
 if M.abandoned or not M.world or accepted_view_session~=M.world.session then return{}end
 return J.decode(J.encode(accepted_view_rows)) -- owned data, never native scene replay
end
M.models=models
M.geometry_signature=function(g)return J.encode(g)end
local visual_pipeline
local snapshot_decoder -- Loaded only for an opt-in wire row; default v2 path is unchanged.
local native,addresses,process_event,world_address,mesh,parent,normal;local materials={}
local bound_context,bound_context_address,bound_world_address,bound_lifetime
local function live(x)return x and x:IsValid()and not x:GetFullName():find('Default__',1,true)end
local function write(name,v)local f=assert(io.open(ROOT..name,'wb'));f:write(J.encode(v));f:close()end
local function address(name)local o=StaticFindObject(name);assert(o and o:IsValid(),name);return o:GetAddress()end
local function context(bind_lifetime)
 local sp=rawget(_G,'PalCraftStandaloneBootstrap')
 if sp then
  local realm=assert(sp.local_realm,'Actual standalone realm required')
  local proof,why=realm:current()
  assert(proof and proof.mode=='standalone',why or'Actual standalone context unavailable')
  local gs,pc,world=proof.game_state,proof.pc,proof.world
  assert(live(gs)and live(pc)and live(world)and gs:HasAuthority(),'Actual standalone native context changed')
  local gs_world,pc_world=gs:GetWorld(),pc:GetWorld()
  assert(live(gs_world)and live(pc_world)and gs_world:GetAddress()==world:GetAddress()
   and pc_world:GetAddress()==world:GetAddress()and world:GetAddress()==proof.world_address,'Actual standalone context world changed')
  if bind_lifetime==true then bound_lifetime={pc=proof.pc,pawn=proof.pawn,host_uid=proof.host_uid,world_id=proof.world_id,
   process_epoch=proof.process_epoch,realm=realm,permission=rawget(_G,'PalCraftStandalonePermissions')}end
  return gs
 end
 for _,a in ipairs(FindAllOf('GameStateBase')or{})do if live(a)then return a end end;error('No game state')
end
local function prepare()
 if native then return end
 native=assert(package.loadlib(dir..'../../../../PalCraftMesh-v6.dll','palcraft_spawn_box'))
 if client then
  mesh=LoadAsset('/Engine/BasicShapes/Cube.Cube');assert(mesh:IsValid(),'Cube asset')
  parent=LoadAsset('/Game/Pal/Model/Prop/Architecture/Architecture_Wood/Material/MI_PalProp_Wall_Wood.MI_PalProp_Wall_Wood')
  assert(parent:IsValid(),'Wood material')
  normal=LoadAsset('/Engine/EngineMaterials/DefaultNormal.DefaultNormal')
 end
 for line in io.lines(dir..'../../../UE4SS.log')do local a=line:match('ProcessEvent address (0x%x+)');if a then process_event=tonumber(a)end end
 assert(process_event,'ProcessEvent address unavailable')
 addresses={}
 for _,name in ipairs({'BoxComponent:SetBoxExtent','PrimitiveComponent:SetCollisionEnabled','PrimitiveComponent:SetGenerateOverlapEvents','PrimitiveComponent:SetCollisionResponseToAllChannels','PrimitiveComponent:SetCollisionResponseToChannel','ActorComponent:SetIsReplicated','Actor:SetReplicates','Actor:SetReplicateMovement','Actor:SetActorHiddenInGame','Actor:K2_DestroyActor'})do addresses[#addresses+1]=address('/Script/Engine.'..name)end
 if client then addresses[1]=address('/Script/Engine.SceneComponent:SetMobility')end
end
local texture_provider,texture_provider_root
local function texture_exists(path)local f=io.open(path,'rb');if not f then return false end;f:close();return true end
local function texture_resource(value)
 local namespace,name=value:match('^([a-z0-9_.%-]+):([a-z0-9_./%-]+)$')
 assert(namespace and name,'Invalid original texture resource id')
 for part in(name..'/'):gmatch('(.-)/')do assert(part~=''and part~='.'and part~='..','Invalid texture resource path')end
 return namespace..'/'..name
end
local function legacy_texture_path(id,texture_name)
 local resource=texture_resource(id or'minecraft:oak_planks')
 local legacy=SHARED..'textures/'..texture_name..'.png'
 if texture_exists(legacy)then return legacy end -- Existing legacy player packages remain valid.
 local info=assert(models and models.status(),'Original model asset package unavailable')
 local assets=assert(info.asset_root,'Original model asset root missing')
 assert(assets:sub(1,#SHARED)==SHARED,'Original model asset root differs from configured bridge')
 local namespace,name=resource:match('^([^/]+)/(.*)$')
 local path=assets..'textures/'..namespace..'/item/'..name..'.png'
 if texture_exists(path)then return path end
 path=assets..'textures/'..namespace..'/block/'..name..'.png'
 if texture_exists(path)then return path end
 -- Stair/slab aliases use the frozen geometry provider's original texture id.
 if name:match('_stairs$')or name:match('_slab$')then
  if texture_provider_root~=assets then
   local version=assert(info.geometry_version,'Original model geometry provider missing')
   assert(version==2 or version==3,'Unsupported original geometry provider')
   texture_provider=dofile(dir..'model_geometry_v'..version..'.lua')
   texture_provider.configure{json=J,root=assets};texture_provider_root=assets
  end
  local groups=texture_provider.geometry(id,'',0,0,0)
  for _,group in ipairs(groups or{})do
   path=assets..'textures/'..texture_resource(group.texture)..'.png'
   if texture_exists(path)then return path end
  end
 end
 local old_fallback=SHARED..'textures/stone.png'
 if texture_exists(old_fallback)then return old_fallback end
 path=assets..'textures/minecraft/block/stone.png'
 assert(texture_exists(path),'Original managed stone texture missing')
 return path
end
local function material_for(id)
 if not client then return 0 end
 local texture_name=(id or 'minecraft:oak_planks'):gsub('^minecraft:',''):gsub('_stairs$',''):gsub('_slab$','')
 if texture_name=='oak'then texture_name='oak_planks'end
 local cached=materials[texture_name]
 if cached and cached.material:IsValid()and cached.texture:IsValid()then return cached.material:GetAddress()end
 materials[texture_name]=nil
 local texture_path=legacy_texture_path(id,texture_name)
 local ctx=context()
 -- Lua userdata caches are not engine GC roots. Reacquire the original asset
 -- immediately before creation; native SetMaterial keeps the original MID /
 -- texture reference chain on the existing component.
 normal=LoadAsset('/Engine/EngineMaterials/DefaultNormal.DefaultNormal')
 parent=LoadAsset('/Game/Pal/Model/Prop/Architecture/Architecture_Wood/Material/MI_PalProp_Wall_Wood.MI_PalProp_Wall_Wood')
 assert(parent and parent:IsValid(),'Wood material unavailable before creation')
 local material=StaticFindObject('/Script/Engine.Default__KismetMaterialLibrary'):CreateDynamicMaterialInstance(ctx,parent,FName('PalCraft_'..texture_name),0)
 assert(material:IsValid(),'Dynamic material')
 local texture=StaticFindObject('/Script/Engine.Default__KismetRenderingLibrary'):ImportFileAsTexture2D(ctx,texture_path)
 assert(texture:IsValid(),'MC texture');texture.Filter=0
 material:SetTextureParameterValue(FName('Base Texture'),texture)
 if normal and normal:IsValid()then material:SetTextureParameterValue(FName('Normal Map'),normal)end
 material:SetScalarParameterValue(FName('Roughness Add'),0.6)
 materials[texture_name]={material=material,texture=texture};return material:GetAddress()
end
local function invoke(action,actor,x,y,z,bounds,id)
 prepare();local ctx=context():GetAddress()
 if not world_address then world_address=ctx end;assert(ctx==world_address,'World changed')
 local b=bounds or FULL[1]
 local p={O.X+(x+(b[1]+b[4])*.5)*100,O.Y-(z+(b[3]+b[6])*.5)*100,O.Z+(y-64+(b[2]+b[5])*.5)*100}
 local fields={ctx,address('/Script/Engine.Default__GameplayStatics'),address(client and '/Script/Engine.StaticMeshActor'or'/Script/Engine.TriggerBox'),address('/Script/Engine.GameplayStatics:BeginDeferredActorSpawnFromClass'),address('/Script/Engine.GameplayStatics:FinishSpawningActor')}
 local material=action==0 and material_for(id)or 0
 local f=assert(io.open(ROOT..'palcraft-spawn-request.bin','wb'))
 f:write(string.pack('<c8I8I8I8I8I8','PALCMSH6',table.unpack(fields)))
 f:write(string.pack('<dddI8I8I8',p[1],p[2],p[3],action,actor or 0,process_event))
 f:write(string.pack('<'..string.rep('I8',10),table.unpack(addresses)))
 f:write(string.pack('<I8I8I8I8ddd',client and mesh:GetAddress()or 0,material,address('/Script/Engine.StaticMeshComponent:SetStaticMesh'),address('/Script/Engine.PrimitiveComponent:SetMaterial'),b[4]-b[1],b[6]-b[3],b[5]-b[2]))
 f:close();native()
 f=assert(io.open(ROOT..'palcraft-spawn-result.json','rb'));local result=J.decode(f:read('*a'));f:close()
 assert(result.ok,'Native block: '..tostring(result.stage));return tonumber(result.actor)
end
local function key(x,y,z)return('%d:%d:%d'):format(x,y,z)end
local function enqueue(kind,x,y,z,geometry)
 if M.chunk_consumer and M.chunk_consumer.filter_legacy(kind,x,y,z,geometry)==false then return end
 local k=key(x,y,z);local pending=M.queued[k]
 if pending then pending[1]=kind;pending[5]=geometry;return end
 local q={kind,x,y,z,geometry};M.queued[k]=q;M.queue[#M.queue+1]=q
end
local function queued_count()return #M.queue-M.queue_head+1 end
-- The existing reducer/journal/timer remains the sole owner. Installing a
-- binding does not destroy old actors: its postcommit callback retires each section.
function M.install_consumer(binding)
 assert(type(binding)=='table'and type(binding.filter_legacy)=='function'
  and type(binding.on_row)=='function'and type(binding.tick)=='function'
  and type(binding.stop)=='function'and type(binding.block_render_entry)=='function','Chunk consumer binding required')
 assert(M.running and not M.error,'Companion is not running')
 assert(not M.chunk_consumer or M.chunk_consumer==binding,'Another chunk consumer owns the journal')
 M.chunk_consumer=binding;return true
end
local world_observers,world_observer_order={},{}
function M.set_world_observer(observer,owner)
 assert(not observer or type(observer)=='table','World observer required')
 owner=owner or'default'
 if observer then
  if not world_observers[owner]then world_observer_order[#world_observer_order+1]=owner end
  world_observers[owner]=observer
 else
  world_observers[owner]=nil
  for i=#world_observer_order,1,-1 do if world_observer_order[i]==owner then table.remove(world_observer_order,i)end end
 end
 if owner=='default'then M.world_observer=observer end
end
M.context=context
function M.context_alive()
 if not bound_context or not bound_context:IsValid()then return false end
 if bound_world_address then
  local good,world=pcall(function()return bound_context:GetWorld()end)
  if not good or not world or not world:IsValid()or world:GetAddress()~=bound_world_address then return false end
 end
 local ok,current=pcall(context)
 if not ok then
  -- Existing native lifetime anchors never substitute for a current proof.
  -- They can retain an idle owned scene; no action, camera or ingest is allowed.
  local good,alive=pcall(function()
   local b=assert(bound_lifetime);local sp=rawget(_G,'PalCraftStandaloneBootstrap')
   assert(sp and sp.local_realm==b.realm and rawget(_G,'PalCraftStandalonePermissions')==b.permission)
   local _,epoch=b.permission.process();assert(epoch==b.process_epoch)
   local pc,pawn=b.pc,b.pawn
   assert(live(pc)and live(pawn)and pc:IsLocalController()==true and pc:HasAuthority()==true
    and pawn:HasAuthority()==true and pawn:IsInitialized()==true and live(pc.Player)
    and pc.Player:GetFullName():match('^PalLocalPlayer '))
   local world=bound_context:GetWorld();local function same(o,address)return live(o)and o:GetAddress()==address end
   local gameplay=StaticFindObject('/Script/Engine.Default__GameplayStatics')
   assert(bound_context:HasAuthority()==true and gameplay and gameplay:IsValid()
    and same(gameplay:GetGameState(pc),bound_context_address)and world:GetFullName():find('MainWorld',1,true))
   assert(same(world,bound_world_address)and same(pc:GetWorld(),bound_world_address)
    and same(pawn:GetWorld(),bound_world_address)and same(pc.Pawn,pawn:GetAddress())
    and same(pc:GetDefaultPlayerCharacter(),pawn:GetAddress())and same(pawn:GetController(),pc:GetAddress()))
   local g=pc:GetPlayerUId()
   local uid=('%08x-%04x-%04x-%04x-%04x%08x'):format(g.A&0xffffffff,(g.B>>16)&0xffff,g.B&0xffff,(g.C>>16)&0xffff,g.C&0xffff,g.D&0xffffffff)
   local name=bound_context:GetWorldSaveDirectoryName();if type(name)~='string'then name=name:ToString()end
   return uid==b.host_uid and name==b.world_id
  end)
  if good and alive then return nil,tostring(current)end
  return false
 end
 return current:GetAddress()==bound_context_address
end
local function observe(method,...)
 -- Snapshot subscriptions before callbacks; each owner sees one reducer row once.
 local callbacks={}
 for _,owner in ipairs(world_observer_order)do
  local observer=world_observers[owner]
  if observer and observer[method]then callbacks[#callbacks+1]=observer[method]end
 end
 local first_ok,first_result
 for i,callback in ipairs(callbacks)do
  local ok,result=pcall(callback,...)
  if not ok then M.observer_error=tostring(result)end
  if i==1 then first_ok,first_result=ok,result end
 end
 return first_ok,first_result
end

local World=dofile(dir..'world_compat.lua')
M.world=World.new({dimension='minecraft:overworld',auto_view=false,
 on_upsert=function(g)enqueue('set',g.at[1],g.at[2],g.at[3],g)end,
 on_remove=function(g)enqueue('clear',g.at[1],g.at[2],g.at[3],g)end,
 on_lifecycle=function(event,row)
  if event.op=='session_reset'then clear_accepted_views()end
  M.last_lifecycle=event
  if visual_pipeline then visual_pipeline.on_lifecycle(event)elseif models and models.block_event then models.block_event(event)end
  if M.chunk_consumer and M.chunk_consumer.on_lifecycle then M.chunk_consumer.on_lifecycle(event,row or M.ingesting_row)end
  observe('on_lifecycle',event,row or M.ingesting_row,M)
  -- Move and acknowledge the host before changing its native view.
  if event.op=='player_view'then M.pending_view=event;return false end
 end,
 on_error=function(event)M.world_error=event end})
function M.set_view(dimension,player)
 M.world:set_view(dimension,player);M.pending_view=nil
 return M.world:status()
end
local function boxes_for(g)
 if not g then return FULL end
 if g.boxes then return g.boxes end
 if g.solid==false or g.non_solid==true or(g.fluid and g.fluid.kind~='none'and not g.fluid.waterlogged and g.solid~=true)then return{}end
 return FULL
end
local function destroy_model(actor)if models and models.release_model then assert(models.release_model(actor,true),'Native model lifetime is not owned by this renderer')else invoke(1,actor,0,64,0)end end
function M.retire_legacy(section,keys,mode)
 assert(not IsInGameThread or IsInGameThread(),'Legacy retirement requires game thread')
 mode=mode or'both';assert(mode=='visual'or mode=='collision'or mode=='both','Retirement mode')
 local result={ok=true,retired=0,remaining=0,errors={}}
 for _,k in ipairs(keys)do
  local entry=M.actors[k]
  if entry then
   local function attempt(callback)
    local ok,why=pcall(callback)
    if not ok then result.ok=false;result.errors[k]=tostring(why)end
    return ok
   end
   if(mode=='visual'or mode=='both')and entry.model then
    if attempt(function()destroy_model(entry.model)end)then entry.model=nil;entry.model_component=nil;entry.model_status='retired_to_chunk'end
   end
   if mode=='collision'or mode=='both'then
    local survivors={}
    for _,h in ipairs(entry.handles)do
     if not attempt(function()invoke(1,h,entry.at[1],entry.at[2],entry.at[3])end)then survivors[#survivors+1]=h end
    end
    entry.handles=survivors
   end
   if not entry.model and #entry.handles==0 then M.actors[k]=nil;result.retired=result.retired+1
   else result.remaining=result.remaining+#entry.handles+(entry.model and 1 or 0)end
  end
 end
 if result.retired>0 then M.changes=M.changes+result.retired end
 return result
end
function M.block_render_entry(dim,at)
 if M.chunk_consumer and M.chunk_consumer.block_render_entry then return M.chunk_consumer.block_render_entry(dim,at)end
 local entry=M.actors[key(at[1],at[2],at[3])]
 if entry and entry.dim==dim then return entry end
end
function M.render_signature(g)
 return J.encode({id=g.id,state=g.state,properties=g.properties,boxes=g.boxes,
  visible=g.visible,render_kind=g.render_kind,fluid=g.fluid,tint_colors=g.tint_colors,
  motion=g.block_entity and g.block_entity.motion})
end
-- Material replies resume the existing logical block or dirty its existing
-- section. They never ingest a synthetic world row or replace a collider.
function M.retry_material_block(block)
 if M.chunk_consumer and M.chunk_consumer.retry_material_block
  and M.chunk_consumer.retry_material_block(block)==true then return true end
 if block.dim~=M.world.dimension then return true end
 local g=M.world:get(block.dim,block.x,block.y,block.z)
 local entry=M.block_render_entry(block.dim,{block.x,block.y,block.z})
 if not g or not entry or g.id~=block.id or g.state~=block.state or entry.visible==false or entry.model then return true end
 local ok,a,b=pcall(models.spawn,context(),O,g,block.x,block.y,block.z)
 if ok then entry.model=a;entry.model_component=a and b or nil;entry.model_status=a and'rendered'or b
 else entry.model_status='model_error: '..tostring(a)end
 if a and ok then M.changes=M.changes+1 end
 return true
end
local function apply(kind,x,y,z,geometry)
 local k=key(x,y,z);local previous=M.actors[k]
 local signature=kind=='set'and J.encode(geometry or {id='minecraft:oak_planks',boxes=FULL})or nil
 if previous and signature==previous.signature then return end
 local render_signature
 if geometry then render_signature=M.render_signature(geometry)end
 if previous and kind=='set'and render_signature==previous.render_signature then
  -- Revision/container bookkeeping must not recreate the static collider or
  -- reset a lid that is currently animating. Logical proof still tracks full g.
  previous.signature=signature;return
 end
 if previous then for _,a in ipairs(previous.handles)do invoke(1,a,x,y,z)end;if previous.model then destroy_model(previous.model)end;M.actors[k]=nil end
 if kind=='set'then
  local entry={handles={},signature=signature,render_signature=render_signature,at={x,y,z},dim=geometry and geometry.dim or M.world.dimension,id=geometry and geometry.id or'minecraft:oak_planks'};M.actors[k]=entry
  local visible=not geometry or(geometry.visible~=false and geometry.render_kind~='none')
  entry.visible=visible
  if models and geometry and visible then
   local ok,a,b=pcall(models.spawn,context(),O,geometry,x,y,z)
   if ok then entry.model=a;entry.model_component=a and b or nil;entry.model_status=a and'rendered'or b
   else entry.model_status='model_error: '..tostring(a)end
  end
  for _,b in ipairs(boxes_for(geometry))do entry.handles[#entry.handles+1]=invoke(client and(minecraft_renderer or entry.model or not visible or(visual_pipeline and visual_pipeline.material_runtime))and 3 or 0,nil,x,y,z,b,entry.id)end
 end
 M.changes=M.changes+1
end
local function update_items()
 if not client or minecraft_renderer then return end
 local f=io.open(SHARED..'drops.json','rb');local data
 if f then local ok,r=pcall(J.decode,f:read('*a'));f:close();if ok and os.time()-(r.unix or 0)<3 and os.time()-(r.unix or 0)>=-5
  and r.world_session==M.world.session and r.dim==M.world.dimension and r.view==M.world.view
  and r.player==M.world.player and not M.pending_view and not M.world.pending_view then data=r end end
 local wanted={}
 for _,d in ipairs(data and data.items or{})do
  local key=tostring(d.id);wanted[key]=true;local entry=M.items[key]
  if not entry then
   local h=invoke(0,nil,d.x,d.y,d.z,{-0.15,0.1,-0.15,0.15,0.4,0.15},d.item)
   local actor;for _,a in ipairs(FindAllOf('StaticMeshActor')or{})do if live(a)and a:GetAddress()==h then actor=a;break end end
   assert(live(actor),'Dropped item actor unavailable');actor:SetActorEnableCollision(false)
   entry={handle=h,actor=actor,item=d.item};M.items[key]=entry
  end
  entry.actor:K2_SetActorLocation({X=O.X+d.x*100,Y=O.Y-d.z*100,Z=O.Z+(d.y-64+.3)*100},false,{},true)
  entry.actor:K2_SetActorRotation({Pitch=0,Yaw=(os.clock()*60)%360,Roll=0},false)
 end
 for k,v in pairs(M.items)do if not wanted[k]then if live(v.actor)then v.actor:K2_DestroyActor()end;M.items[k]=nil end end
end
-- One private row at a time. Checkpoints are reached only in Lua data
-- preparation; reducer callbacks, row publication, assets and native ABI calls
-- remain indivisible on the same game thread. No second reader or timer exists.
local reader_work
local reader_file_bytes=0 -- Actual local seek result, never an incoming row field.
local function clear_reader_work()
 reader_work=nil;M.ingesting_row=nil;M.reader_row_pending=nil
end
local function consume_line(job,checkpoint)
 local decode_started=timing_start();local row=J.decode_cooperative(job.line,nil,checkpoint)
 local transport_decoded=false
 if row.t=='blocks'and row.v~=nil and row.v~=2 then
  local decoded,expanded,commit_decoder=pcall(function()
   snapshot_decoder=snapshot_decoder or dofile(dir..'snapshot_transport.lua').new({json=J,world=M.world})
   return snapshot_decoder:expand(row,checkpoint)
  end)
  if not decoded then
   job.phase='row_ingest'
   M.world.needs_resync=true;M.world_error={reason='snapshot_transport'};M.chunk_consumer_error='snapshot_transport'
   if M.chunk_consumer then checkpoint(function()M.chunk_consumer.on_row(row,false,'snapshot_transport')end)end
   error(expanded,0) -- Original outer pcall stops M.running before any END.
  end
  row=expanded;transport_decoded=true;job.commit_decoder=commit_decoder
 end
 timing_finish('row_decode',decode_started and decode_started+job.suspended)
 job.phase='row_ingest';checkpoint(true)
 if row.t=='blocks'then
  local accepted,reason=checkpoint(function()
   M.reader_row_pending=true
   M.ingesting_row=row;local world_started=timing_start()
   local accepted,reason=M.world:ingest(row)
    if accepted==true and reason=='applied'and job.commit_decoder then
     job.commit_decoder();job.commit_decoder=nil
    end
   timing_finish('world_ingest',world_started);M.ingesting_row=nil
   return accepted,reason
  end)
  if accepted==true and reason=='applied'and row.v==2 and row.session==M.world.session then
   if accepted_view_session~=row.session then clear_accepted_views();accepted_view_session=row.session end
   local original
   for _,event in ipairs(row.lifecycle or{})do if event.op=='player_view'then
    if not accepted_view_rows[event.player]then
     assert(accepted_view_count<64,'Accepted player-view cache capacity reached');accepted_view_count=accepted_view_count+1
    end
    original=original or J.decode(J.encode(row))
    accepted_view_rows[event.player]=original
   end end
  end
  if not accepted then M.world_error={reason=reason}end
  while M.chunk_consumer do
   local consumer=M.chunk_consumer
   local companion_started=timing_start();local suspended=job.suspended
   job.phase='companion_views_ingest'
   local routed,why
   if consumer.cooperative_rows then routed,why=consumer.on_row(row,accepted,reason,checkpoint)
   else routed,why=checkpoint(function()return consumer.on_row(row,accepted,reason)end)end
   timing_finish('companion_views_ingest',companion_started and companion_started+job.suspended-suspended)
   if M.chunk_consumer==consumer then
    if routed==false then M.chunk_consumer_error=why end
    break
   end
   -- A host/view factory can replace its native consumer between cooperative
   -- callbacks. Reuse this complete decoded row and its ORIGINAL World result,
   -- without a second World ingest/dictionary commit or a journal seek. The
   -- current consumer validates/applies its whole row behind the same pending
   -- readiness fence. With no consumer, canonical World remains the bootstrap
   -- source for the next region; no retired native plan is reported as applied.
   checkpoint(true)
  end
  if transport_decoded and accepted~=true then
   M.world.needs_resync=true;M.chunk_consumer_error='snapshot_transport:world_rejected'
   error('snapshot_transport:world_rejected',0)
  end
  checkpoint(function()observe('on_row',row,accepted,reason,M)end)
 elseif client and row.t=='material_tint'and visual_pipeline and visual_pipeline.material_runtime then
  -- This is the SAME authenticated native event journal and reader.
  local accepted,reason=checkpoint(function()return visual_pipeline.accept_material_tint(row)end)
  M.material_reply_status={request_id=row.request_id,accepted=accepted,reason=reason}
 elseif client and(row.t=='entity_visual_asset'or row.t=='entity_visual_cache'or row.t=='entity_visual_cache_chunk')then
  -- Reuse the sole authenticated journal; capture rows never enter the world reducer.
  if visual_pipeline then
   local accepted,reason=checkpoint(function()return visual_pipeline.receive_capture(row)end)
   M.capture_reply_status={t=row.t,accepted=accepted,reason=reason}
  end
 end

end
local function begin_reader_work(line,clock)
 local job={line=line,phase='row_decode',suspended=0,checkpoints=0}
 local function checkpoint(force)
  if type(force)=='function'then
   -- Invoke callbacks/row publication on the original Lua/game-thread stack.
   -- A coroutine only requests the call; it never runs an Unreal/native callback.
   job.main_call=force;job.main_duration=0
   local suspended=timing_start();coroutine.yield('reader_main_call')
   if suspended then job.suspended=job.suspended+os.clock()-suspended-job.main_duration end
   local result=job.main_result;job.main_result=nil
   assert(result,'Missing reader main-stack result')
   if not result[1]then error(result[2],0)end
   return table.unpack(result,2,result.n)
  end
  job.checkpoints=job.checkpoints+1
  if force or job.checkpoints%32==0 then
   -- Actual elapsed allowance decides suspension; no arbitrary metadata-node
   -- count forces an otherwise fast row to wait for another 50ms callback.
   if clock()>=job.deadline then
    local suspended=timing_start();coroutine.yield('reader_prepare')
    if suspended then job.suspended=job.suspended+os.clock()-suspended end
   end
  end
 end
 job.co=coroutine.create(function()consume_line(job,checkpoint)end)
 return job
end
function M.status()
 local started=timing_start()
 local n,shapes,drops,model_count=0,0,0,0;local types,unconverted={},{};for _ in pairs(M.items)do drops=drops+1 end
 for _,a in pairs(M.actors)do n=n+1;shapes=shapes+#a.handles;types[a.id]=(types[a.id]or 0)+1;if a.model then model_count=model_count+1 elseif client and a.visible~=false then unconverted[a.id]=a.model_status or'basic_mesh'end end
 local result={running=M.running,error=M.error,blocks=n,shapes=shapes,models=model_count,unconverted=unconverted,drops=drops,types=types,pending=queued_count(),changes=M.changes,offset=M.offset,reader_work={phase=reader_work and reader_work.phase or'idle',pending_row=reader_work~=nil,buffered_bytes=#M.pending},side=client and'client'or'server',render=client and'native_unreal_mesh'or'collision',version=9,model_renderer=models and models.status(),world_state=M.world:status(),world_error=M.world_error,pending_view=M.pending_view,observer_error=M.observer_error,chunk_consumer_error=M.chunk_consumer_error,chunk_consumer=M.chunk_consumer and M.chunk_consumer.status and M.chunk_consumer.status(),visual_pipeline=visual_pipeline and visual_pipeline.status(),context_unavailable=M.context_unavailable,origin=O}
 timing_finish('status',started)
 if aggregate_timing then result.resource_timing=timing_snapshot()end
 return result
end
M.status_json=function()return J.encode(M.status())end
function M.stop(context_alive)
 clear_reader_work()
 if snapshot_decoder then snapshot_decoder:reset()end
 if context_alive==false or(client and not M.context_alive())then M.abandon();return M.status()end
 M.running=false
 -- Shared Models.reset must run last: text/entities and legacy block models
 -- still own lifetime records while their explicit cleanup is in progress.
 if visual_pipeline then visual_pipeline.stop()end
 for _,drop in pairs(M.items)do if live(drop.actor)then drop.actor:K2_DestroyActor()end end
 M.items={}
 for k,entry in pairs(M.actors)do
  local retired=M.retire_legacy(nil,{k},'both')
  assert(retired.ok,'Legacy stop cleanup failed: '..J.encode(retired.errors))
 end
 if M.chunk_consumer then M.chunk_consumer.stop(true);M.chunk_consumer=nil end
 materials={};parent=nil;normal=nil;texture_provider=nil;texture_provider_root=nil
 return M.status()
end
function M.abandon()
 clear_reader_work()
 if snapshot_decoder then snapshot_decoder:reset()end
 if visual_pipeline then visual_pipeline.stop(false)end
 if M.chunk_consumer then M.chunk_consumer.stop(false);M.chunk_consumer=nil end
 if models and models.abandon_models then models.abandon_models()end
 M.running=false;M.actors={};M.items={};M.queue={};M.queued={};M.queue_head=1;M.pending=''
 materials={};parent=nil;normal=nil;texture_provider=nil;texture_provider_root=nil
 M.ingesting_row=nil;M.pending_view=nil;M.world_observer=nil;M.abandoned=true
 clear_accepted_views()
 world_observers={};world_observer_order={}
 bound_context=nil;bound_context_address=nil;bound_world_address=nil;bound_lifetime=nil
end
local tick
tick=function()
 if not M.running then return end
 local tick_started=timing_start()
 local realm
 local ok,e=pcall(function()
  local sp=client and rawget(_G,'PalCraftStandaloneBootstrap')
  if sp then
   local current=assert(sp.local_realm,'Actual standalone realm required')
   current:begin_frame();realm=current -- Close only the frame this callback acquired.
  end
  M.context_unavailable=nil
  if client and bound_context then
   local alive,why=M.context_alive()
   if alive==false then M.abandon();return end
   if alive~=true then M.context_unavailable=why;return end
  end
  if client and not bound_context then
   bound_context=context(true);bound_context_address=bound_context:GetAddress()
   local ok,world=pcall(function()return bound_context:GetWorld()end)
   if ok and world and world:IsValid()then bound_world_address=world:GetAddress()end
  end
  if client and models and not M.visual_pipeline_checked then
   M.visual_pipeline_checked=true
   local f=io.open(SHARED..'native-visual-settings.json','rb')
   if f then
    local config=J.decode(f:read('*a'));f:close()
    if config.enabled==true and config.version==1 then
     visual_pipeline=dofile(dir..'native_visual_pipeline.lua').new({models=models,json=J,bridge_root=SHARED,origin=O,context=context,companion=M})
     M.visual_pipeline=visual_pipeline;_G.PalCraftNativeEntityRenderer=visual_pipeline.entity_renderer
    end
   end
  end
  if not M.cleaned then
   M.cleaned=true;local owner=context():GetAddress()
   for _,a in ipairs(FindAllOf(client and 'StaticMeshActor'or'TriggerBox')or{})do
    if live(a)then
     local o=a:GetOwner();local p=a:K2_GetActorLocation()
     if live(o)and o:GetAddress()==owner and math.abs(p.X-O.X)<6400 and math.abs(p.Y-O.Y)<6400 then invoke(1,a:GetAddress(),0,64,0)end
    end
   end
  end
  local clock=M.chunk_consumer and M.chunk_consumer.clock or os.clock
  local frame_budget=M.chunk_consumer and M.chunk_consumer.frame_budget_ms or 2
  -- Loading throughput comes from current owned state or ACTUAL buffered bytes.
  -- Rollback/prepare errors do not strand existing backlog at a tiny allowance.
  -- A JSON row never supplies an arbitrary budget, timeout or readiness value.
  local loading=(M.chunk_consumer and M.chunk_consumer.loading and M.chunk_consumer.loading())
   or next(M.world.snapshots)~=nil or reader_file_bytes-M.offset>=65536 or #M.pending>=65536 or(reader_work and #reader_work.line>=65536)
  local reader_budget=loading and 24 or 2
  local pipeline_started=clock()
  local pipeline_deadline=pipeline_started+(reader_budget+frame_budget)/1000
  local reader_deadline=pipeline_started+reader_budget/1000
  local native_steps=M.chunk_consumer and M.chunk_consumer.frame_steps or 128
  -- Full target ENDs and geometry visit ordinary cells one bounded unit at a
  -- time. During loading, elapsed time owns the allowance; a tiny fixed unit
  -- cap must not waste it across 50ms callbacks. Idle play keeps its old cap.
  if loading then native_steps=math.max(native_steps,4096)end
  local function native_tick(budget)
   if budget<=0 or native_steps<=0 then return end
   local result
   if M.chunk_consumer then
    local started=timing_start();result=M.chunk_consumer.tick(budget,native_steps);timing_finish('chunk_tick',started)
   else result=M.world:tick(budget,native_steps)end
   native_steps=math.max(0,native_steps-(result and result.steps or 0))
  end
  if loading and(not reader_work or reader_work.phase=='row_decode')then
   -- END/geometry work must get a real turn while the journal is busy. This is
   -- the same 26ms pipeline, not another timer or allowance. Never interleave a
   -- partially published World/views row. Pure JSON decode owns no native state.
   native_tick(math.min(12,math.max(0,(pipeline_deadline-clock())*1000)))
   -- A cheap/finished native turn must not strand its unused part of the SAME
   -- pipeline allowance. A full12ms turn naturally leaves14ms for this reader.
   reader_deadline=pipeline_deadline
  end
  local batch_started=timing_start()
  local rows,reads=0,0
  local max_reads=loading and 4 or 1 -- Same clock budget; at most1MiB local IO.
  while clock()<reader_deadline and rows<128 do
   if not reader_work then
    local last=M.pending:find('\n',1,true)
    while not last and reads<max_reads and clock()<reader_deadline do
     reads=reads+1
     local read_started=timing_start();local f=io.open(EVENT_PATH,'rb')
     local bytes=''
     if f then
      reader_file_bytes=f:seek('end')or reader_file_bytes
      f:seek('set',M.offset);bytes=f:read(262144)or'';M.offset=f:seek();f:close()
      M.pending=M.pending..bytes
     end
     timing_finish('reader_io',read_started)
     last=M.pending:find('\n',1,true)
     if not last then assert(#M.pending<=1048576,'JSON: input exceeds max_bytes')end
     if #bytes==0 then break end
    end
    if not last then break end
    local line=M.pending:sub(1,last-1);M.pending=M.pending:sub(last+1)
    rows=rows+1
    if #line>0 then reader_work=begin_reader_work(line,clock)end
   end
   if reader_work then
    reader_work.deadline=reader_deadline;reader_work.checkpoints=0
    if reader_work.main_call then
     local job=reader_work;local callback=job.main_call;job.main_call=nil
     local started=timing_start();job.main_result=table.pack(pcall(callback))
     if started then job.main_duration=os.clock()-started end
     if reader_work~=job then break end -- A lifecycle callback may stop/abandon.
     if not job.main_result[1]then local why=job.main_result[2];clear_reader_work();error(why,0)end
    else
     local resumed,why=coroutine.resume(reader_work.co)
     if not resumed then clear_reader_work();error(why,0)end
     if coroutine.status(reader_work.co)=='dead'then clear_reader_work()
     elseif not reader_work.main_call then break end
    end
   end
  end
  timing_finish('reader_batch',batch_started)
  M.item_tick=(M.item_tick or 0)+1;if client and M.item_tick%4==0 then update_items()end
  for _=1,math.min(4,queued_count())do
   local q=M.queue[M.queue_head];M.queue[M.queue_head]=false;M.queue_head=M.queue_head+1
   M.queued[key(q[2],q[3],q[4])]=nil
   if not M.chunk_consumer or M.chunk_consumer.filter_legacy(q[1],q[2],q[3],q[4],q[5])~=false then apply(table.unpack(q))end
  end
  if M.queue_head>#M.queue then M.queue={};M.queue_head=1 end
  -- After World accepts a row, its END callbacks and native schedulers wait
  -- until ALL child preparations and the original row publication have finished.
  -- Pure JSON preparation may overlap work already accepted on earlier rows.
  if not reader_work or reader_work.phase=='row_decode'then
   -- Spend only the unspent time AND steps after complete row publication.
   native_tick(math.max(0,(pipeline_deadline-clock())*1000))
  end
  if visual_pipeline then
   local visual_started=timing_start()
   local time=StaticFindObject('/Script/Engine.Default__GameplayStatics')
   visual_pipeline.tick(time:GetWorldDeltaSeconds(context()),time:GetTimeSeconds(context()))
   timing_finish('visual_tick',visual_started)
  end
  observe('tick',M)
 end)
 timing_finish('tick_body',tick_started)
 if not ok then M.error=tostring(e);M.running=false end
 if realm then
  local status_started=timing_start()
  local written,why=pcall(function()write('palcraft-collision-status.json',M.status())end)
  timing_finish('status_write',status_started)
  realm:end_frame()
  if not written then error(why,0)end
 else
  local status_started=timing_start()
  write('palcraft-collision-status.json',M.status())
  timing_finish('status_write',status_started)
 end
 if M.running then ExecuteInGameThreadWithDelay(50,tick)end
end
ExecuteInGameThreadWithDelay(500,tick)
return M
