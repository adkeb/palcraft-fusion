-- Observer only. Native Pal bodies are real replicated actors; this client never spawns combat bodies or sends damage.
local E={}
local function live(a)return a and a:IsValid()and not a:GetFullName():find('Default__',1,true)end
local function guid(g)
 return('%08x-%04x-%04x-%04x-%04x%08x'):format(g.A&0xffffffff,(g.B>>16)&0xffff,g.B&0xffff,(g.C>>16)&0xffff,g.C&0xffff,g.D&0xffffffff)
end
function E.new(o)
 assert(IsInGameThread(),'Entity observer must run on game thread')
 local J=assert(o.json);local root=assert(o.root):gsub('\\','/'):gsub('/?$','/')
 local now=o.now or os.time
 local realm=o.local_realm;local realm_scope
 local function pin_realm(proof)
  realm_scope={mode=proof.mode,server_session_id=proof.server_session_id,realm_generation=proof.realm_generation,
   world_address=proof.world_address,world_id=proof.world_id,host_uid=proof.host_uid,
   world_save_root=proof.world_save_root,process_epoch=proof.process_epoch}
 end
 if realm then
  local proof,why=realm:current()
  if proof then
   assert(proof.mode=='standalone'and realm:validate(proof)==true,'Verified entity local realm required: '..tostring(why))
   assert(proof.server_session_id==o.session and proof.world_id==o.world_id and proof.host_uid==o.player_uid,
    'Entity host identity differs from actual local realm')
   pin_realm(proof)
  end
 end
 local M={running=true,views={},revision=-1,pending_models=true,phase='waiting_for_authority'};local actor_bindings,projectile_bindings={},{}
 local function read(name)
  if o.read then return o.read(name)end
  local f=io.open(root..name,'rb');if not f then return end;local raw=f:read('*a');f:close();assert(#raw<=1048576,'Observer snapshot too large');return J.decode(raw)
 end
 local function fresh(q)return q and type(q.unix)=='number'and now()-q.unix>=-5 and now()-q.unix<=3 end
 local function session(pc)
  if realm then
   if not realm_scope then
    local proof=realm:current()
    if not proof or proof.mode~='standalone'or proof.server_session_id~=o.session
     or proof.world_id~=o.world_id or proof.host_uid~=o.player_uid or realm:validate(proof,pc)~=true then return end
    pin_realm(proof)
   end
   if realm:validate(realm_scope,pc)==true then return realm_scope.server_session_id end
   return
  end
  for _,g in ipairs(FindAllOf('PalGameStateInGame')or{})do if live(g)then local id=type(g.ServerSessionId)=='string'and g.ServerSessionId or g.ServerSessionId:ToString();if id==o.session then return id end end end
 end
 local function clear_views(context_alive)
  if o.renderer then for _,v in pairs(M.views)do if v.render_handle then o.renderer.remove(v.render_handle,context_alive)end end end
  M.views={};M.rendered=0;M.native_bodies=0;M.projectile_views=0;M.pending_models=true;actor_bindings={};projectile_bindings={}
 end
 function M.verify_actor(row,actor)
  if row.category=='projectile'then
   local binding=projectile_bindings[row.id]
   return M.running and actor==nil and binding~=nil and binding.row==row
    and row.id=='mc:'..row.uuid and binding.projection.uuid==row.uuid and binding.projection.owner==row.owner
    and binding.projection.source_epoch==row.source_epoch and binding.projection.mc_epoch==row.mc_epoch
    and binding.projection.dimension==row.dimension
  end
  local binding=actor_bindings[row.id]
  return M.running and binding~=nil and binding.row==row and binding.row.dimension==row.dimension
   and binding.actor==actor and live(actor)and actor:GetAddress()==binding.address
 end
 local function body_matches(b,scene)
  if not scene or not scene.fence or b.dimension~=scene.fence.dim or not b.origin then return false end
  for _,k in ipairs({'X','Y','Z'})do if math.abs(b.origin[k]-scene.origin[k])>1e-6 then return false end end
  for _,s in ipairs(b.scopes or{})do
   if s.mc_uuid==scene.fence.mc_uuid and s.pal_uid==o.player_uid and s.world_session==scene.fence.world_session
    and s.view==scene.fence.view then return true end
  end
  return false
 end
 local function inside(r,b)
  return b and r.x>=b[1]and r.y>=b[2]and r.z>=b[3]and r.x<b[4]and r.y<b[5]and r.z<b[6]
 end
 local function projectile_matches(b,r,scene,state,pal)
  if not scene or not scene.fence or not inside(r,scene.bounds)or not body_matches(b,scene)
   or b.category~='projectile'or b.visual_only~=true or b.phase~='active'or b.id~=r.id or b.uuid~=r.uuid
   or r.id~='mc:'..r.uuid or b.owner~=r.owner or b.dimension~=r.dimension or b.source_epoch~=state.epoch
   or r.source_epoch~=state.epoch or b.mc_epoch~=state.mc_epoch or r.mc_epoch~=state.mc_epoch
   or scene.fence.mc_epoch~=state.mc_epoch or b.projection_epoch~=pal.epoch then return false end
  if scene.region_id and b.region_id~=scene.region_id then return false end
  for _,v in ipairs(b.scopes or{})do
   if v.mc_uuid==scene.fence.mc_uuid and v.pal_uid==o.player_uid and v.world_session==scene.fence.world_session
    and v.view==scene.fence.view and v.mc_epoch==state.mc_epoch and v.session_id==scene.fence.session_id
    and v.generation==scene.fence.generation and inside(r,v.bounds)then return true end
  end
  return false
 end
 function M.tick(pc)
  assert(IsInGameThread(),'Observer tick must run on game thread')
  if not M.running then return end
  if not live(pc)or not session(pc)then clear_views(false);M.phase='other_or_unloaded_session';return end
  local state=read('mc-state.json');local pal=read('pal-state.json')
  if not fresh(state)or not fresh(pal)or state.session~=o.session or pal.session~=o.session
   or state.authority~='mc_server'or pal.authority~='pal_server'then clear_views();M.phase='authority_stale';return end
  if M.source_epoch~=state.epoch or M.mc_epoch~=state.mc_epoch or M.projection_epoch~=pal.epoch then
   clear_views();M.source_epoch=state.epoch;M.mc_epoch=state.mc_epoch;M.projection_epoch=pal.epoch
  end
  local actors={};local utility=StaticFindObject('/Script/Pal.Default__PalUtility')
  for _,a in ipairs(FindAllOf('PalCharacter')or{})do
   if live(a)and utility and utility:IsValid()then
    local good,id=pcall(function()
     local cp=a:GetCharacterParameterComponent();local ip=cp:GetIndividualParameter();local manager=utility:GetCharacterManager(a)
     local handle=manager:GetIndividualHandleFromCharacterParameter(ip);local value=handle:GetIndividualID()
     return 'pal:'..guid(value.PlayerUId)..'/'..guid(value.InstanceId)
    end)
    if good then actors[id]=a end
   end
  end
  local bindings={};local scene=o.current_view and o.current_view()
  for _,b in ipairs(pal.bodies or{})do if b.source_epoch==state.epoch and b.body_epoch==pal.epoch and b.phase=='active'
   and body_matches(b,scene)then bindings[b.id]=b end end
  local projections={}
  for _,b in ipairs(pal.projectiles or{})do
   if b.source_epoch==state.epoch and b.mc_epoch==state.mc_epoch and b.projection_epoch==pal.epoch then
    projections[b.id]=projections[b.id]or{};projections[b.id][#projections[b.id]+1]=b
   end
  end
  -- Publish the actual current snapshot/native_id/Actor pairing BEFORE calling
  -- the captured renderer, including the first spawn. No nearest-Actor lookup.
  actor_bindings={};projectile_bindings={}
  for _,r in ipairs(state.entities or{})do
   if r.category=='mob'and(r.alive or(r.death_time or 0)>0 and(r.death_time or 0)<=20)then
    local b=bindings[r.id];local a=b and b.dimension==r.dimension and actors[b.native_id]
    if a then actor_bindings[r.id]={row=r,actor=a,address=a:GetAddress(),native_id=b.native_id,body_epoch=pal.epoch}end
   elseif r.category=='projectile'and r.alive and r.visual_only==true and r.damage_authority=='mc_server'then
    for _,projection in ipairs(projections[r.id]or{})do
     if projectile_matches(projection,r,scene,state,pal)then
      projectile_bindings[r.id]={row=r,projection=projection};break
     end
    end
   end
  end
  local next_views={};local rendered,native_bodies,projectile_views=0,0,0
  for _,r in ipairs(state.entities or{})do
   if r.category=='mob'and(r.alive or(r.death_time or 0)>0 and(r.death_time or 0)<=20)then
    local binding=bindings[r.id];local a=binding and binding.dimension==r.dimension and actors[binding.native_id]
    if a then
     local prior=M.views[r.id]
     if prior and prior.render_handle and(prior.native_id~=binding.native_id or prior.body_epoch~=pal.epoch
      or not live(prior.actor)or prior.actor:GetAddress()~=a:GetAddress())then
      o.renderer.remove(prior.render_handle);prior=nil
     end
     local view={id=r.id,kind=r.kind,actor=a,state=r,native_id=binding.native_id,body_epoch=pal.epoch,render='native_pal_surrogate_pending_mc_model'}
     -- A renderer may be supplied by the native owner only when it implements real world meshes/animations.
     if o.renderer then
      local handle=prior and prior.render_handle or o.renderer.spawn(r,a)
      if handle then
       local ready=o.renderer.update(handle,r,a);view.render_handle=handle
       if ready~=false then view.render='mc_world_model';rendered=rendered+1 end
      end
     end
     next_views[r.id]=view
     native_bodies=native_bodies+1
    end
   elseif r.category=='projectile'and projectile_bindings[r.id]then
    local binding=projectile_bindings[r.id];local prior=M.views[r.id]
    local key=J.encode({state.epoch,state.mc_epoch,pal.epoch,scene.fence.world_session,scene.fence.dim,
     scene.fence.view,scene.fence.mapping,scene.fence.session_id,scene.fence.generation,binding.projection.region_id,scene.origin,scene.bounds})
    if prior and prior.render_handle and(prior.category~='projectile'or prior.scope_key~=key or prior.owner~=r.owner)then
     o.renderer.remove(prior.render_handle);prior=nil
    end
    local view={id=r.id,kind=r.kind,category='projectile',owner=r.owner,state=r,scope_key=key,
     render='authenticated_projectile_model_pending',source_epoch=state.epoch,mc_epoch=state.mc_epoch}
    if o.renderer then
     local handle=prior and prior.render_handle or o.renderer.spawn(r,nil)
     if handle then
      local ready=o.renderer.update(handle,r,nil);view.render_handle=handle
      if ready~=false then view.render='mc_world_projectile';rendered=rendered+1 end
     end
    end
    next_views[r.id]=view;projectile_views=projectile_views+1
   end
  end
  if o.renderer then for id,v in pairs(M.views)do if not next_views[id]and v.render_handle then o.renderer.remove(v.render_handle)end end end
  M.views=next_views;M.revision=state.revision;M.phase='observing_native_bodies';M.rendered=rendered
  M.native_bodies=native_bodies;M.projectile_views=projectile_views
  local n=0;for _ in pairs(next_views)do n=n+1 end;M.pending_models=not o.renderer or rendered<n
 end
 function M.vitals(pc)
  if not live(pc)or not session(pc)then return {ok=false,status='unloaded_or_other_session'}end
  local uid=guid(pc:GetPlayerUId());local pal=read('pal-state.json');local mc=read('mc-state.json')
  if not fresh(pal)or not fresh(mc)or pal.session~=o.session or mc.session~=o.session then return {ok=false,player_uid=uid,status='authority_stale'}end
  local p,m
  for _,r in ipairs(pal.entities or{})do if r.player and r.player_uid==uid then p=r;break end end
  for _,r in ipairs(mc.player_vitals or{})do if r.pal_uid==uid then m=r;break end end
  if not p or not m then return {ok=false,player_uid=uid,status='verified_vitals_unavailable',pal_present=p~=nil,mc_present=m~=nil}end
  return {ok=true,player_uid=uid,server_session_id=o.session,player_health_authority='pal_server',
   pal={hp=p.hp,max_hp=p.max_hp,shield=p.shield,max_shield=p.max_shield,alive=p.alive,dying=p.dying,
    full_stomach=p.full_stomach,max_full_stomach=p.max_full_stomach,epoch=pal.epoch,revision=pal.revision,unix=pal.unix},
   mc={mc_uuid=m.mc_uuid,hearts=m.hearts,max_hearts=m.max_hearts,food=m.food,epoch=mc.epoch,revision=mc.revision,unix=mc.unix},
   expected_mc_health=p.alive and not p.dying and p.hp/p.max_hp*20 or 0}
 end
 function M.status()
  local n=0;for _ in pairs(M.views)do n=n+1 end
  return {running=M.running,phase=M.phase,authority='observer_only',native_bodies=M.native_bodies or 0,
   projectile_views=M.projectile_views or 0,observed_views=n,mc_models=M.rendered or 0,
   pending_mc_models_and_animations=M.pending_models,damage_events_sent=0,combat_bodies_spawned=0,revision=M.revision}
 end
 function M.stop(context_alive)
  clear_views(context_alive);M.running=false;M.phase='stopped';return M.status()
 end
 return M
end
return E
