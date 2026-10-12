-- Pal server authority for real actor hit bodies and native combat. Load once and tick on the game thread.
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local P=dofile(dir..'entity_protocol.lua')
local E={}
local ZERO={A=0,B=0,C=0,D=0}
local function live(a)return a and a:IsValid()and not a:GetFullName():find('Default__',1,true)end
local function str(v)return type(v)=='string'and v or v:ToString()end
local function guid(g)return('%08x-%04x-%04x-%04x-%04x%08x'):format(g.A&0xffffffff,(g.B>>16)&0xffff,g.B&0xffff,(g.C>>16)&0xffff,g.C&0xffff,g.D&0xffffffff)end
local function plain_guid(g)return {A=g.A,B=g.B,C=g.C,D=g.D}end
local function unwrap(v)return v and v.get and v:get()or v end
local DEFAULT_SPECIES={['minecraft:sheep']='SheepBall',['minecraft:cow']='CowPal',['minecraft:chicken']='ChickenPal',
 ['minecraft:pig']='Boar',['minecraft:wolf']='Garm',['minecraft:cat']='PinkCat',['minecraft:rabbit']='CuteFox',
 ['minecraft:zombie']='DreamDemon',['minecraft:husk']='DreamDemon',['minecraft:drowned']='DreamDemon',
 ['minecraft:skeleton']='DarkCrow',['minecraft:stray']='DarkCrow',['minecraft:creeper']='GhostBeast',
 ['minecraft:spider']='Garm',['minecraft:cave_spider']='Garm',['minecraft:slime']='NegativeKoala',
 ['minecraft:phantom']='NightFox',['minecraft:bat']='DarkCrow',['minecraft:blaze']='FlameBambi',
 ['minecraft:enderman']='DarkScorpion',['minecraft:villager']='SheepBall'}

function E.new(o)
 o=o or{};assert(IsInGameThread(),'Entities must be initialized on the game thread')
 local root=assert(o.root,'Entity transport directory required'):gsub('\\','/'):gsub('/?$','/')
 local J=assert(o.json,'JSON adapter required');local now=o.now or os.time
 assert(o.origin,'World origin required');assert(type(o.views)=='function','Committed entity world views required')
 local scale=o.pal_damage_per_mc_health or 50;assert(P.finite(scale)and scale>0,'Damage conversion required')
 local function read(name)
  if o.read then return o.read(name)end
  local path=(name:match('^%a:[/\\]')or name:sub(1,1)=='/')and name or root..name
  local f=io.open(path,'rb');if not f then return end
  local size=f:seek('end');assert(size<=1048576,'Entity message too large');f:seek('set');local raw=f:read('*a');f:close();return J.decode(raw)
 end
 local function write(name,v)
  if o.write then return o.write(name,v)end
  local f=assert(io.open(root..name..'.tmp','wb'));assert(f:write(J.encode(v)));f:close();os.remove(root..name);assert(os.rename(root..name..'.tmp',root..name))
 end
 local utility=StaticFindObject('/Script/Pal.Default__PalUtility')
 local fp=StaticFindObject('/Script/Pal.Default__FixedPoint64MathLibrary')
 local ids=StaticFindObject('/Script/Engine.Default__KismetGuidLibrary')
 assert(utility and utility:IsValid()and fp and fp:IsValid()and ids and ids:IsValid(),'Native utilities unavailable')
 local realm=o.local_realm;local realm_scope;local gs
 if realm then
  local proof,why=realm:current();assert(proof,tostring(why));assert(proof.mode=='standalone'and realm:validate(proof)==true,'Verified local realm required')
  gs=proof.game_state
  realm_scope={mode=proof.mode,server_session_id=proof.server_session_id,realm_generation=proof.realm_generation,
   world_address=proof.world_address,world_id=proof.world_id,host_uid=proof.host_uid,world_save_root=proof.world_save_root,process_epoch=proof.process_epoch}
 else
  for _,a in ipairs(FindAllOf('PalGameStateInGame')or{})do if live(a)and a:HasAuthority()then gs=a;break end end
 end
 assert(gs,'Authoritative Pal game state required; client observer cannot run server entities')
 assert(live(gs)and gs:HasAuthority(),'Authoritative Pal game state required')
 local session=realm_scope and realm_scope.server_session_id or str(gs.ServerSessionId);assert(not o.session or o.session==session,'Pal session mismatch')
 local function current_authority(object)
  if realm then
   local proof,why=realm:current();assert(proof,tostring(why))
   assert(proof.mode=='standalone'and realm:validate(realm_scope)==true and live(proof.game_state)and proof.game_state:GetAddress()==gs:GetAddress(),'Standalone entity lifecycle changed')
   if object then assert(realm:same_world(object,proof)==true,'Entity object belongs to another current world')end
   return proof
  end
  assert(live(gs)and str(gs.ServerSessionId)==session,'Pal world changed')
 end
 local function player_controllers()
  if realm then
   local proof=current_authority(gs);local pc=proof.pc
   assert(live(pc)and pc:HasAuthority()and guid(pc:GetPlayerUId())==proof.host_uid
    and live(pc.Pawn)and live(proof.pawn)and pc.Pawn:GetAddress()==proof.pawn:GetAddress(),'Actual standalone player controller changed')
   return{pc}
  end
  return FindAllOf('PalPlayerController')or{}
 end
 local epoch=guid(ids:NewGuid());local manager=utility:GetCharacterManager(gs);assert(live(manager),'Character manager unavailable')
 local database
 for _,a in ipairs(FindAllOf('PalDatabaseCharacterParameter')or{})do if live(a)then database=a;break end end
 assert(live(database),'Character database unavailable')
 local M={running=true,session=session,epoch=epoch,revision=0,ticks=0,bodies={},projectiles={},native={},by_actor={},by_parameter={},
  hooks={},errors={},hit_attribution={},native_frame_pending={},confirmed={spawns=0,native_damage_observations=0,pal_damage=0,deaths=0},unprojected={},scenes={},player_scenes={},phase='waiting_for_mc_server'}
 local function numeric(v)return type(v)=='number'and v or fp:Convert_FixedPoint64ToFloat(v)end
 local function parameter(a)local cp=a:GetCharacterParameterComponent();assert(live(cp),'Character component unavailable');local ip=cp:GetIndividualParameter();assert(live(ip),'Individual parameter unavailable');return cp,ip end
 local function id_for(a)
  local cp,ip=parameter(a);local h=manager:GetIndividualHandleFromCharacterParameter(ip);assert(live(h),'Individual handle unavailable')
  local id=h:GetIndividualID();return 'pal:'..guid(id.PlayerUId)..'/'..guid(id.InstanceId),cp,ip,h
 end
 local function world(r,scene)local O=scene.origin;return {X=O.X+r.x*100,Y=O.Y-r.z*100,Z=O.Z+(r.y-64)*100}end
 local function mc(p,scene)local O=scene.origin;return (p.X-O.X)/100,64+(p.Z-O.Z)/100,-(p.Y-O.Y)/100 end
 local function inside(r,b)return r.x>=b[1]and r.y>=b[2]and r.z>=b[3]and r.x<b[4]and r.y<b[5]and r.z<b[6]end
 local function covered(r,scene)
  for _,b in ipairs(scene.coverages)do if inside(r,b)then return true end end;return false
 end
 local function projectile_projection(r,scene,q)
  -- An MC contact never requests a Pal Character body. This is only the exact
  -- UUID's committed native mapping, consumed by the personal visual observer.
  local scopes=J.array()
  for _,v in ipairs(scene.players)do if inside(r,v.bounds)and v.mc_epoch==r.mc_epoch then
   for _,accepted in ipairs(r.view_scopes)do
    if accepted.mc_uuid==v.mc_uuid and accepted.pal_uid==v.pal_uid and accepted.session_id==v.session_id
     and accepted.generation==v.generation and accepted.mc_epoch==v.mc_epoch
     and accepted.world_session==v.world_session and accepted.dim==scene.dim and accepted.view==v.view then
     scopes[#scopes+1]=v;break
    end
   end
  end end
  if #scopes==0 then return end
  return{id=r.id,uuid=r.uuid,kind=r.kind,owner=r.owner,category='projectile',phase='active',visual_only=true,
   source_epoch=q.epoch,mc_epoch=q.mc_epoch,projection_epoch=epoch,dimension=r.dimension,
   region_id=scene.region_id,origin=scene.origin,scopes=scopes}
 end
 local function body_for(id,target)
  for _,e in pairs(M.bodies)do
   if e.id==id and e.phase=='active'and not e.retiring and not e.scene_pending
    and e.scene.region_id==target.scene.region_id and e.state.dimension==target.dimension then return e end
  end
 end
 local function guard(e,a)
  current_authority(a)
  assert(not live(e.actor)or e.actor:GetAddress()==a:GetAddress(),'Owned native actor changed before retirement')
  e.actor=a;e.actor_addresses=e.actor_addresses or{};e.actor_addresses[a:GetAddress()]=true;M.by_actor[a:GetAddress()]=e
  local cp=a:GetCharacterParameterComponent()
  if live(cp)then
   e.cp=cp;e.parameter_addresses=e.parameter_addresses or{};e.parameter_addresses[cp:GetAddress()]=true
   M.by_parameter[cp:GetAddress()]=e
  end
  return cp
 end
 local function suspend(e)
  e.scene_pending=true
  if live(e.actor)then
   current_authority(e.actor);e.actor:SetActorHiddenInGame(true);e.actor:SetActorEnableCollision(false)
  end
  if live(e.ip)then e.ip:SetCanTargetFromAI(false)end
 end
 local function retirements()
  local pending=0
  for key,e in pairs(M.bodies)do if e.retiring then
   local a=live(e.handle)and e.handle:TryGetIndividualActor()or nil
   if live(a)then guard(e,a)end
   -- A death notification alone is not completed native destruction. Keep the
   -- original actor/component guards while either real actor remains valid.
   if live(a)or live(e.actor)then pending=pending+1
   else
    for address in pairs(e.actor_addresses or{})do if M.by_actor[address]==e then M.by_actor[address]=nil end end
    for address in pairs(e.parameter_addresses or{})do if M.by_parameter[address]==e then M.by_parameter[address]=nil end end
    M.bodies[key]=nil
   end
  end end
  M.cleanup_pending=pending
  if M.stop_requested and pending==0 then
   for _,h in pairs(M.hooks)do UnregisterHook(h.path,h.pre,h.post)end;M.hooks={};M.phase='stopped'
  end
 end
 local function remove(e,reason)
  if e.retiring then return end
  current_authority(gs)
  local a=live(e.handle)and e.handle:TryGetIndividualActor()or nil
  if live(a)then guard(e,a)end
  e.retiring=true;e.phase='retiring';e.pending_reason=reason
  suspend(e)
  -- Mark retirement before the original synchronous/asynchronous death route.
  -- It must never fall through as an ordinary Pal death/drop event.
  if live(e.handle)then manager:DespawnCharacterByHandle(e.handle,nil)end
 end
 local function awaiting(e,phase,reason)
  e.phase=phase;e.pending_reason=reason;e.initialization_stalled=now()-e.requested>=10
  return false -- The real handle remains owned; elapsed time is not native readiness.
 end
 local function pal_ai_class(class)
  local seen={}
  for _=1,64 do
   if not live(class)then return false end
   local at=class:GetAddress();if seen[at]then return false end;seen[at]=true
   if class:GetFullName()=='Class /Script/Pal.PalAIController'then return true end
   class=class:GetSuperStruct()
  end
  return false
 end
 -- ClassProperty already returns a UClass UObject (including a null wrapper),
 -- not a hook RemoteUnrealParam. Never call the generic parameter get() here.
 local function optional_pal_class(read_class)
  local ok,class=pcall(function()
   local value=read_class()
   if pal_ai_class(value)then return value end
  end)
  return ok and class or nil
 end
 local function standard_pal_controller_class()
  -- Cached original object dump: concrete Wild Blueprint/CDO, derived through
  -- BP_MonsterAIControllerBase_C from the real /Script/Pal.PalAIController.
  local path='/Game/Pal/Blueprint/Controller/Monster/BP_MonsterAIController_Wild.BP_MonsterAIController_Wild_C'
  return optional_pal_class(function()
   local class=StaticFindObject(path)
   if not class or not class:IsValid()or class:GetFullName()~='BlueprintGeneratedClass '..path then return end
   local cdo=class:GetCDO()
   if cdo and cdo:IsValid()and cdo:IsA('/Script/Pal.PalAIController')then return class end
  end)
 end
 local function configure(e)
  local a=e.handle:TryGetIndividualActor();if not live(a)then return awaiting(e,'awaiting_native_actor')end
  current_authority(a)
  assert(a:HasAuthority()and a:IsA('/Script/Pal.PalCharacter')and not a:IsA('/Script/Pal.PalPlayerCharacter'),
   'Spawned body lacks its actual non-player authority')
  -- Guard the actual actor/component before activation can initialize or damage it.
  local cp=guard(e,a)
  local movement=a.CharacterMovement
  if not live(movement)then return awaiting(e,'awaiting_native_movement')end
  movement:DisableMovement();a:SetActorEnableCollision(false)
  if not e.activation_requested then e.activation_requested=true;a:SetActiveActor(true)end
  local controller=a:GetController()
  if live(controller)then
   current_authority(controller);assert(controller:HasAuthority(),'Body controller lacks authority')
   if not controller:IsA('/Script/Pal.PalAIController')then
    M.errors[e.id]='body_controller_is_not_pal_ai';return awaiting(e,'native_controller_type_error')
   end
   controller:SetActiveAI(false)
  end
  if not a:IsInitialized()then return awaiting(e,'awaiting_native_initialization')end
  if not live(cp)then return awaiting(e,'awaiting_native_parameters','character_component_unavailable')end
  local ip=cp:GetIndividualParameter()
  if not live(ip)then return awaiting(e,'awaiting_native_parameters','individual_parameter_unavailable')end
  if numeric(cp:GetMaxHP())<=0 then return awaiting(e,'awaiting_native_parameters','max_hp_not_initialized')end
  e.cp,e.ip=cp,ip
  if not e.guard_registered then e.original_hp=numeric(cp:GetHP());e.guard_registered=true end
  if not e.parameters_configured then
   ip:SetUncapturable(true);ip:SetDisableNaturalHealing(FName('PalCraftMCBody'),true);ip:SetDisableNaturalUpdate(FName('PalCraftMCBody'),true)
   ip:SetCanTargetFromAI(true);e.parameters_configured=true
   local individual=e.handle:GetIndividualID()
   e.native_id='pal:'..guid(individual.PlayerUId)..'/'..guid(individual.InstanceId)
  end
  if not live(controller)and not e.controller_requested then
   -- Prefer this real actor's default class, then the game's actual standard
   -- wild Pal controller. Never overwrite its class or retry uncertain creation.
   local class=optional_pal_class(function()return a.AIControllerClass end);local from_actor=class~=nil
   if not from_actor then
    class=optional_pal_class(function()
     local cdo=a:GetClass():GetCDO()
     if cdo and cdo:IsValid()then return cdo.AIControllerClass end
    end)
   end
   if not class then class=standard_pal_controller_class()end
   if not class then return awaiting(e,'awaiting_native_controller','actual_pal_controller_class_unavailable')end
   e.controller_requested=true
   local ok,why=pcall(function()
    if from_actor then a:SpawnDefaultController()
    else utility:SpawnControllerAndPossess(class,a)end
   end)
   if not ok then
    e.controller_error=tostring(why);M.errors[e.id]=e.controller_error
    return awaiting(e,'native_controller_call_uncertain',e.controller_error)
   end
   controller=a:GetController()
  end
  if not live(controller)then return awaiting(e,'awaiting_native_controller',e.controller_error)end
  current_authority(controller);assert(controller:HasAuthority(),'Body controller lacks authority')
  if not controller:IsA('/Script/Pal.PalAIController')then
   M.errors[e.id]='body_controller_is_not_pal_ai';return awaiting(e,'native_controller_type_error')
  end
  local possessed=controller.Pawn
  if not live(possessed)or possessed:GetAddress()~=a:GetAddress()then
   return awaiting(e,'awaiting_native_controller','controller_has_not_possessed_body')
  end
  controller:SetActiveAI(false);movement:DisableMovement();e.controller=controller
  if not e.spawn_confirmed then M.confirmed.spawns=M.confirmed.spawns+1;e.spawn_confirmed=true end
  e.phase='active';e.pending_reason=nil;e.initialization_stalled=false
  return true
 end
 local native_frames
 local function body_frames()
  if native_frames then return native_frames end
  assert(type(o.native_frame_factory)=='function','Actual native entity frame factory runtime-required')
  native_frames=assert(o.native_frame_factory(M),'Actual native entity frame owner adapter required')
  return native_frames
 end
 local function spawn(r,scene,key)
  current_authority(gs)
  for _,e in pairs(M.bodies)do if e.id==r.id and e.retiring then M.unprojected[r.id]='native_retirement_pending';return nil end end
  assert(M.hooks.damage,'Native damage hook must exist before a body can be spawned')
  local species=(o.species or DEFAULT_SPECIES)[r.kind]or'SheepBall'
  local loc=world(r,scene);loc.Z=loc.Z+r.height*50
  local name='PalCraftMC_'..r.id:sub(4):gsub('%-','')..'_'..guid(ids:NewGuid()):gsub('%-','')
  local bound,adapter=pcall(body_frames)
  if not bound then
   local detail={phase='native_entity_frame_runtime_required',error=tostring(adapter),target_call_attempted=false}
   M.native_frame_pending[key]=detail;M.unprojected[r.id]=detail.phase;return nil
  end
  local handle,detail=adapter.spawn_body{key=key,body_id=r.id,region_id=scene.region_id,
   species=species,level=o.body_level or 1,zero_guid=ZERO,nickname='MC '..r.kind,
   spawn_parameters={Name=name,Owner=gs,SpawnLocation=loc,
    SpawnRotation={Pitch=0,Yaw=-90-r.yaw,Roll=0},SpawnScale={X=1,Y=1,Z=1},SpawnCollisionHandlingOverride=2,
    bAlwaysRelevant=false,bNeedAdjustToFloor=false,bStartAsInactivePalCharacter=true}}
  if not handle then M.native_frame_pending[key]=detail;M.unprojected[r.id]=detail.phase;return nil end
  assert(live(handle),'Dynamic Spawn did not return the original live IndividualHandle')
  M.native_frame_pending[key]=nil
  local e={id=r.id,state=r,scene=scene,handle=handle,phase='awaiting_native_actor',species=species,requested=now(),name=name}
  M.bodies[key]=e;configure(e);return e
 end
 local function update_body(e,r,scene)
  if e.retiring then return end
  e.state=r;if scene then e.scene=scene;e.missing=0 end
  if not e.actor or not live(e.actor)or e.phase~='active'then
   if not configure(e)then if not scene then suspend(e)end;return end
  end
  -- HP is never written to a real Pal, including while its scene is unavailable.
  if numeric(e.cp:GetHP())~=e.original_hp then
   M.errors[e.id]='surrogate_native_hp_changed';M.phase='native_damage_guard_failed';M.running=false
   error('Native damage guard failed for '..e.id)
  end
  if not scene then suspend(e);return end
  e.scene_pending=false;e.actor:SetActorHiddenInGame(false)
  local p=world(r,scene);local half=e.actor.CapsuleComponent:GetScaledCapsuleHalfHeight();p.Z=p.Z+half
  e.actor:K2_SetActorLocation(p,false,{},true);e.actor:K2_SetActorRotation({Pitch=0,Yaw=-90-r.yaw,Roll=0},false)
  e.actor:SetActorEnableCollision(r.alive==true);e.ip:SetCanTargetFromAI(r.alive==true)
  e.actor:ForceNetUpdate()
 end
 local function authenticated_sessions()
  local table=read(o.sessions_file or'../auth/authenticated-sessions.json');if not table then return nil,'missing_authenticated_sessions'end
  local age=now()-(table.updated_unix or 0)
  if table.v~=2 or age< -5 or age>5 or table.server_session_id~=session then return nil,'stale_authenticated_sessions'end
  local world_id=o.world_id or str(gs:GetWorldSaveDirectoryName())
  if table.world_id~=world_id then return nil,'world_identity_mismatch'end
  return table
 end
 local function authenticated_player(mc_uuid,proof)
  local table,why=authenticated_sessions();if not table then return nil,why end
  for _,r in ipairs(table.sessions or{})do
   if r.mc_uuid==mc_uuid and not r.legacy and P.uuid(r.pal_uid)and (r.expires_at or 0)>now()then
    if not proof or proof.mc_uuid~=r.mc_uuid or proof.pal_uid~=r.pal_uid or proof.world_id~=table.world_id
      or proof.server_session_id~=session or proof.session_id~=r.session_id or proof.generation~=r.generation then return nil,'source_connection_generation_mismatch'end
    for _,pc in ipairs(player_controllers())do
     if live(pc)and pc:HasAuthority()and guid(pc:GetPlayerUId())==r.pal_uid and live(pc.Pawn)then return pc.Pawn,r end
    end
   end
  end
  return nil,'unbound_or_offline_source_player'
 end
 local function environmental_proxy(q,target)
  assert(not target.player and q.source_proxy==true,'Native non-player proxy environment required')
  assert(q.kind=='minecraft:lava'or q.kind=='minecraft:in_fire'or q.kind=='minecraft:on_fire','Non-player environment currently supports actual fire/lava; aquatic drowning is native')
  local state=read('mc-state.json');assert(state and state.session==session and state.epoch==M.protocol.source_epoch and now()-state.unix>=-5 and now()-state.unix<=3,'Fresh MC proxy authority required')
  local pos=target.actor:K2_GetActorLocation();local half=target.actor.CapsuleComponent:GetScaledCapsuleHalfHeight()
  local x,y,z=mc({X=pos.X,Y=pos.Y,Z=pos.Z-half},target.scene)
  for _,r in ipairs(state.host_proxies or{})do
   if r.id==q.source and r.pal_id==q.target and r.dimension==target.dimension then
    assert((r.x-x)^2+(r.y-y)^2+(r.z-z)^2<=25,'Native target moved out of MC contact proxy bounds')
    if o.environment_contact then assert(o.environment_contact(q,target)==true,'Native exact committed fluid contact not proven')end
    return true
   end
  end
  error('MC environment source is not the target native Pal proxy')
 end
 local function anonymous_contact_target(q,target)
  assert(q.anonymous_contact==true and q.contact_authority=='vanilla_server_hurt'and q.contact_dimension==target.dimension,'Actual anonymous target contact required')
  if target.player then
   local proof=assert(q.target_player_session,'Actual contacted player binding required')
   local actor=authenticated_player(proof.mc_uuid,proof)
   assert(actor and actor:GetAddress()==target.actor:GetAddress(),'Anonymous contact player scope changed')
   return
  end
  local state=read('mc-state.json')
  assert(state and state.session==session and state.epoch==M.protocol.source_epoch and state.mc_epoch==q.mc_epoch
   and now()-state.unix>=-5 and now()-state.unix<=3,'Fresh MC contact target authority required')
  local p=target.actor:K2_GetActorLocation();local half=target.actor.CapsuleComponent:GetScaledCapsuleHalfHeight()
  local x,y,z=mc({X=p.X,Y=p.Y,Z=p.Z-half},target.scene)
  for _,r in ipairs(state.host_proxies or{})do
   if r.id==q.contact_target_entity and r.pal_id==q.target and r.dimension==target.dimension then
    assert((r.x-x)^2+(r.y-y)^2+(r.z-z)^2<=25,'Actual contacted proxy left its native target');return
   end
  end
  error('Anonymous contact is not the current actual native target proxy')
 end
 local combat_frame
 local Effects=dofile(dir..'combat_effects_native.lua')
 local function native_combat(make,attacker,defender,group)
  if not combat_frame then
   local permissions=assert(rawget(_G,'PalCraftStandalonePermissions'),'Actual combat process permissions required')
   combat_frame=dofile(dir..'runtime/combat_damage_frame.lua').new{json=J,owner=M,utility=utility,realm=realm,permissions=permissions,
    verify_owner=function(object,proof)
     assert(IsInGameThread()and rawget(_G,'PalCraftEntityAuthority')==M,'Original combat owner changed')
     assert(realm and realm:validate(proof,proof.pc),'Actual original combat realm required')
     current_authority(gs)
     return object and object:IsValid()and utility:IsValid()and object:GetAddress()==utility:GetAddress()
    end}
  end
  return combat_frame.process(make,attacker,defender,group)
 end
 local function apply(q)
  assert(IsInGameThread(),'Native combat requires game thread')
  local target=M.native[q.target];assert(target and live(target.actor),'Real Pal target unavailable')
  current_authority(target.actor)
  assert(q.dimension==target.dimension or(q.dimension==nil and target.dimension=='minecraft:overworld'),'Native damage world changed')
  local cp=target.cp;assert(not cp:IsDead(),'Target already dead')
  local attacker,binding
  local function held_projectile(reason)
   return{ok=false,accepted=false,status='held_native_projectile_attacker',reason=reason,
    native_damage_observed=false,native_route='none',native_mutation_attempted=false,drop_owner='palworld'}
  end
  local anonymous=q.anonymous_contact==true
  if anonymous then anonymous_contact_target(q,target)end
  if q.direct_entity and not anonymous then
   if not q.projectile_owner_present then return held_projectile('actual_projectile_has_no_owner')end
   if not q.projectile_owner_loaded then return held_projectile('actual_projectile_owner_unloaded')end
   if q.environment then return held_projectile('projectile_cannot_use_environmental_damage')end
  end
  if anonymous then -- No current native attacker is needed; keep the actual MC cause identity.
  elseif q.source_player then
   attacker,binding=authenticated_player(q.source:sub(4),q.player_session)
   if not attacker and q.direct_entity then return held_projectile('verified_player_unavailable:'..tostring(binding))end
   assert(attacker,'Verified player unavailable: '..tostring(binding))
  elseif not q.environment then
   local body=body_for(q.source,target)
   if q.direct_entity and(not body or body.phase~='active'or not live(body.actor))then return held_projectile('exact_committed_owner_body_unavailable')end
   assert(body and body.phase=='active'and live(body.actor),'MC attacker body unavailable');attacker=body.actor
  end
  if q.effect_only then
   local actual=Effects.apply(q,target,{json=J,authorize=current_authority})
   return{ok=actual.complete,status=actual.complete and'actual_native_effects_observed'or'native_effects_partial_or_unmapped',
    native_mutation_attempted=actual.native_attempts>0,native_effects=actual,parent_hit=q.parent_hit,
    damage_applied=false,drop_owner='palworld'}
  end
  local before,shield_before=numeric(cp:GetHP()),numeric(target.ip:GetShieldHP())
  local alive_before,dying_before=not cp:IsDead(),cp:IsDying()
  local power=math.max(1,math.floor(q.amount*scale+.5))
  local frame_receipt
  if anonymous then
   -- Existing native environmental damage consumes this one real vanilla hurt.
   -- Cached EPalDeadType.Attack=1; native shield remains authoritative.
   M.hit_attribution[q.target]={id=q.id,source=q.source,direct_entity=q.anonymous_direct_entity,
    dimension=q.dimension,source_epoch=q.source_epoch,mc_epoch=q.mc_epoch}
   target.actor.DamageReactionComponent:SlipDamage(power,false,1,false)
  elseif q.environment then
   if target.player then
    local bound=authenticated_player(q.source:sub(4),q.player_session);assert(bound and bound:GetAddress()==target.actor:GetAddress(),'Environmental damage player mismatch')
   else environmental_proxy(q,target)end
   local dead={['minecraft:fall']=4,['minecraft:drown']=7,['minecraft:on_fire']=6,['minecraft:in_fire']=6,['minecraft:lava']=6,['minecraft:starve']=0,['minecraft:poison']=5}
   local kind=dead[q.kind];assert(kind~=nil,'Environmental damage kind pending native mapping: '..q.kind)
   target.actor.DamageReactionComponent:SlipDamage(power,true,kind,false)
  else
   local _,ip=parameter(attacker)
   local make={Attacker=attacker,Defender=target.actor,Power=power,Category=0,Element=1,AttackType=q.source_player and 1 or 0,WeaponType=0,
    HitLocation=target.actor:K2_GetActorLocation(),IsLeanBack=false,IsBlow=false,SneakAttackRate=1,DamageRatePerCollision=1,
    PvPBuildingDamageRate=1,PvPPlayerToGuildPalDamageRate=1,CollectionObjectDamageRate=1,WeaponDamageRatePvP=1,
    bAttackableToFriend=false,NoDamage=false,IgnoreShield=false,IgnorePlayerEquipItemDamage=false,bCannotKill=false,
    bIsExplosionDamage=q.kind=='minecraft:fireworks'or q.kind:find('explosion',1,true)~=nil}
   -- Actual native constructor output stays opaque through its complete copy
   -- into the original damage consumer. No 744-byte old Lua wrapper is called.
   frame_receipt=native_combat(make,attacker,target.actor,plain_guid(ip:GetGroupId()))
  end
  local after,shield_after=numeric(cp:GetHP()),numeric(target.ip:GetShieldHP())
  local observed=M.last_native_damage and M.last_native_damage.defender==q.target and M.last_native_damage.serial>M.current_apply_serial
  local changed=after~=before or shield_after~=shield_before or alive_before~=not cp:IsDead()or dying_before~=cp:IsDying()
  if anonymous and not changed and not observed and M.hit_attribution[q.target]and M.hit_attribution[q.target].id==q.id then M.hit_attribution[q.target]=nil end
  if changed then M.confirmed.pal_damage=M.confirmed.pal_damage+1 end
  local effects
  if(q.effects and#q.effects>0)or(q.fire_ticks or 0)>0 then
   if not cp:IsDead()and(changed or(observed and P.finite(M.last_native_damage.amount)and M.last_native_damage.amount>0))then
    effects=Effects.apply(q,target,{json=J,authorize=current_authority})
   else effects={native_attempts=0,native_observed=0,complete=false,reason='primary_native_damage_not_accepted',receipts=J.array()}end
  end
  return {ok=changed or observed,accepted=changed,native_damage_observed=observed==true,
   status=changed and'applied'or observed and'blocked_by_native_rules'or'pending_native_confirmation',
   before_hp=before,after_hp=after,before_shield=shield_before,after_shield=shield_after,alive=not cp:IsDead(),dying=cp:IsDying(),
   before_alive=alive_before,before_dying=dying_before,native_effects=effects,native_parameter_frames=frame_receipt,
   native_route=anonymous and'SlipDamage_actual_anonymous_contact'or q.environment and'SlipDamage'or'ProcessDamageAndPlayEffectsByDamageInfo',native_mutation_attempted=true,player_attributed=binding~=nil,drop_owner='palworld'}
 end
 local protocol=P.new{session=session,epoch=epoch,read=read,write=write,now=now,apply=function(q)
  M.current_apply_serial=M.damage_serial or 0;M.applying_damage=q
  local ok,result=pcall(apply,q);M.applying_damage=nil
  if not ok then error(result)end;return result
 end}
 M.protocol=protocol
 local food_native,food_protocol,food_error
 local function native_food()
  assert(o.food_enabled~=false,'MC food disabled')
  if not food_native then food_native=dofile(dir..'food_native.lua').new{game_state=gs,epoch=epoch,fixed=fp,now=now}end
  return food_native
 end
 local function fresh_food_mc()
  local state=read('mc-state.json')
  if not state or state.v~=1 or state.t~='entity_snapshot'or state.authority~='mc_server'or state.session~=session
    or not protocol.source_epoch or state.epoch~=protocol.source_epoch or not P.finite(state.unix)
    or now()-state.unix< -5 or now()-state.unix>3 then return nil end
  return state
 end
 if o.food_enabled~=false then
   food_protocol=dofile(dir..'food_protocol.lua').new{protocol=P,session=session,epoch=epoch,source_epoch=function()return protocol.source_epoch end,
    read=read,write=write,apply=function(q)
     current_authority(gs)
     local state=assert(fresh_food_mc(),'Fresh MC food authority required')
     local present=false
     for _,v in ipairs(state.player_vitals or{})do if v.mc_uuid==q.source:sub(4)and v.pal_uid==q.player_session.pal_uid then present=true;break end end
     assert(present,'Food consumer absent from current MC authority')
     local target=assert(M.native[q.target],'Food target not in native authority snapshot')
     local a,b=authenticated_player(q.source:sub(4),q.player_session)
     assert(a and target.player and a:GetAddress()==target.actor:GetAddress(),'Food consumer identity mismatch')
     assert(a:IsInitialized(),'Native food consumer not initialized')
     return native_food().apply(q,target)
    end}
 end
 local function native_damage(context,damage_param)
  local cp=unwrap(context);if not live(cp)then return end
  local owner=cp:GetOwner();if not live(owner)or not owner:HasAuthority()then return end
  local result=unwrap(damage_param);local body=M.by_parameter[cp:GetAddress()]or M.by_actor[owner:GetAddress()]
  local attacker_body=live(result.Attacker)and M.by_actor[result.Attacker:GetAddress()]
  -- The actual callback can expose a newly initialized CP before activation
  -- returns. Keep its owner guard even if the authority/transport check fails.
  if body then
   M.by_parameter[cp:GetAddress()]=body;body.cp=cp;body.parameter_addresses=body.parameter_addresses or{}
   body.parameter_addresses[cp:GetAddress()]=true
  end
  if M.stop_requested and not body and not attacker_body then
   if pcall(current_authority,gs)then retirements()end;return
  end
  current_authority(owner)
  M.damage_serial=(M.damage_serial or 0)+1
  if not body and attacker_body then
   local expected=M.applying_damage;local target_id=id_for(owner)
   if not expected or expected.source~=attacker_body.id or expected.target~=target_id then
    result.Damage=0;result.ActualDamage=0;result.bCannotKill=true
    M.suppressed_surrogate_attacks=(M.suppressed_surrogate_attacks or 0)+1;return
   end
  end
  if body then
   local amount=result.Damage
   -- Only this server HP-stage hook forwards damage. Client FX and subsequent damage/death hooks never do.
   if P.finite(amount)and amount>0 and M.running and not body.retiring and not body.scene_pending and protocol.source_epoch then
    local attacker=result.Attacker
    if live(attacker)and not M.by_actor[attacker:GetAddress()]then
     local from=id_for(attacker);local id=guid(ids:NewGuid())
     local q={v=1,t='entity_damage',authority='pal_server',session=session,id=id,source_epoch=epoch,
      target_epoch=protocol.source_epoch,target=body.id,source=from,amount=amount/scale,kind='pal:native',unix=now(),dimension=body.state.dimension}
     assert(P.finite(q.amount)and q.amount<=10000,'Native damage conversion limit')
     write('pal-hit-'..id..'.json',q);M.confirmed.native_damage_observations=M.confirmed.native_damage_observations+1
    end
   end
   -- Surrogate native HP/death is disabled at the normal HP stage; MC owns the only death and loot.
   result.Damage=0;result.ActualDamage=0;result.bCannotKill=true
  else
   local defender=id_for(owner)
   M.last_native_damage={defender=defender,serial=M.damage_serial,amount=result.Damage}
   local expected=M.applying_damage
   if expected and expected.target==defender and P.finite(result.Damage)and result.Damage>0 then
    M.hit_attribution[defender]={id=expected.id,source=expected.source,direct_entity=expected.direct_entity,
     projectile_owner=expected.projectile_owner,dimension=expected.dimension,source_epoch=expected.source_epoch,mc_epoch=expected.mc_epoch}
   else M.hit_attribution[defender]=nil end -- a later ordinary Pal hit retains its own native killer
  end
 end
 local function hook(path,pre,post)
  local fn=StaticFindObject(path);assert(live(fn),'Missing native function '..path)
  local a,b=RegisterHook(path,pre,post);assert(a and b,'Native hook registration did not return both IDs')
  return {path=path,pre=a,post=b}
 end
 M.hooks.damage=hook('/Script/Pal.PalCharacterParameterComponent:OnDamage',function(c,d)
  local ok,why=pcall(native_damage,c,d)
  if not ok then M.phase='native_hook_error';M.errors.damage=tostring(why);M.running=false
   -- If transport fails, still prevent a native surrogate kill/reward. Never silently revert to two authorities.
   local cp=unwrap(c);local body=live(cp)and M.by_parameter[cp:GetAddress()]
   if body then local result=unwrap(d);result.Damage=0;result.ActualDamage=0;result.bCannotKill=true end
  end
 end)
 M.hooks.death=hook('/Script/Pal.PalCharacter:OnDeadCharacter',function()end,function(c,d)
  local a=unwrap(c);if not live(a)or not a:HasAuthority()then return end
  local body=M.by_actor[a:GetAddress()]
  if M.stop_requested and not body then
   if pcall(current_authority,gs)then retirements()end;return
  end
  local valid,why=pcall(current_authority,a);if not valid then M.phase='native_hook_error';M.errors.death=tostring(why);M.running=false;return end
  if body then
   if body.retiring then body.native_death_seen=true;return end
   M.phase='unexpected_surrogate_death';M.errors.death='Native death guard failed';M.running=false;return
  end
  local ok,id=pcall(id_for,a);if not ok then M.errors.death=tostring(id);return end
  if not M.dead_seen then M.dead_seen={}end
  if not M.dead_seen[id]then M.dead_seen[id]=true;M.confirmed.deaths=M.confirmed.deaths+1
   local event={v=1,t='entity_death',authority='pal_server',session=session,epoch=epoch,entity=id,drop_owner='palworld',unix=now()}
   local hit=M.hit_attribution[id]
   if hit then event.contact_id=hit.id;event.killer=hit.source;event.direct_entity=hit.direct_entity;event.projectile_owner=hit.projectile_owner
    event.dimension=hit.dimension;event.source_epoch=hit.source_epoch;event.mc_epoch=hit.mc_epoch end
   write('pal-death-'..guid(ids:NewGuid())..'.json',event)
   M.hit_attribution[id]=nil
  end
 end)
 local function scan()
  local rows=J.array();M.native={}
  for _,a in ipairs(FindAllOf('PalCharacter')or{})do
   if live(a)and a:HasAuthority()and not M.by_actor[a:GetAddress()]then
    local player=a:IsA('/Script/Pal.PalPlayerCharacter')
    local pos=a:K2_GetActorLocation();local scene
    if player then for _,s in ipairs(M.player_scenes)do
     if live(s.player_actor)and s.player_actor:GetAddress()==a:GetAddress()then scene=s;break end
    end end
    if not scene then for _,s in pairs(M.scenes)do
     for _,c in ipairs(s.centers)do
      if (pos.X-c.X)^2+(pos.Y-c.Y)^2+(pos.Z-c.Z)^2<=9600^2 then scene=s;break end
     end
     if scene then break end
    end end
    if scene then
     local ok,id,cp,ip,h=pcall(id_for,a)
     if ok then
      local individual=h:GetIndividualID();local capsule=a.CapsuleComponent
      local half=live(capsule)and capsule:GetScaledCapsuleHalfHeight()or 90
      local radius=live(capsule)and capsule:GetScaledCapsuleRadius()or 30
      local x,y,z=mc({X=pos.X,Y=pos.Y,Z=pos.Z-half},scene)
      local row={id=id,kind=str(ip:GetCharacterID()),x=x,y=y,z=z,yaw=-90-a:K2_GetActorRotation().Yaw,
       hp=numeric(cp:GetHP()),max_hp=numeric(cp:GetMaxHP()),shield=numeric(ip:GetShieldHP()),max_shield=numeric(ip:GetShieldMaxHP()),
       width=radius*2/100,height=half*2/100,alive=not cp:IsDead(),dying=cp:IsDying(),player=player,
       full_stomach=cp:GetFullStomach(),max_full_stomach=cp:GetMaxFullStomach(),
       player_uid=guid(individual.PlayerUId),group=guid(ip:GetGroupId()),dimension=scene.dim}
      if scene.player_only then
       -- The real controller/possessed pawn binding owns the player account;
       -- retain the manager's actual IndividualID separately as this row's id.
       assert(player and P.uuid(scene.player_uid),'Actual player account source required')
       row.player_uid=scene.player_uid
      end
      local controller=a:GetController()
      if live(controller)and not player and controller:IsA('/Script/Pal.PalAIController')then
       local hate=controller:GetHateSystem();if live(hate)then local target=hate:FindMostHateTarget();if live(target)then local b=M.by_actor[target:GetAddress()];row.target=b and b.id or nil end end
      end
      if scene.player_only or covered(row,scene)then
       rows[#rows+1]=row;M.native[id]={actor=a,cp=cp,ip=ip,handle=h,player=player,scene=scene,dimension=scene.dim}
      end
      if #rows>=512 then break end
     else M.errors[a:GetFullName()]=tostring(id)end
    end
   end
  end
  local food={v=1,enabled=o.food_enabled~=false,ready_players=J.array(),confirmed_native_effects=food_native and food_native.confirmed or 0,
   phase='waiting_verified_mc_session',readiness_scope='owned_provider_available_exact_item_CanUse_only_on_paid_request'}
  local state=o.food_enabled~=false and fresh_food_mc()
  local sessions=state and #(state.player_vitals or{})>0 and authenticated_sessions()
  if sessions then
   local seen={}
   for _,v in ipairs(state.player_vitals or{})do
    for _,binding in ipairs(sessions.sessions or{})do
     if v.mc_uuid==binding.mc_uuid and v.pal_uid==binding.pal_uid and not seen[v.pal_uid]then
      local proof={mc_uuid=v.mc_uuid,pal_uid=v.pal_uid,world_id=sessions.world_id,server_session_id=session,session_id=binding.session_id,generation=binding.generation}
      local actor=authenticated_player(v.mc_uuid,proof)
      if actor then for id,e in pairs(M.native)do
       if e.player and e.actor:GetAddress()==actor:GetAddress()then
        e.id=id
        local ok,ready=pcall(function()return native_food().readiness(e)end)
        if ok and ready then seen[v.pal_uid]=true;food.ready_players[#food.ready_players+1]=id;food.phase='owned_provider_available';food_error=nil
        elseif not ok then food_error=tostring(ready);food.phase='native_provider_pending'
        else food.phase='native_provider_pending'end
        break
       end
      end end
     end
    end
   end
  end
  food.error=food_error;M.food_phase=food.phase
  local bodies=J.array()
  for _,e in pairs(M.bodies)do if e.native_id and e.phase=='active'and not e.scene_pending and live(e.actor)then
   local scopes=J.array();for _,v in ipairs(e.scene.players)do if inside(e.state,v.bounds)then scopes[#scopes+1]=v end end
   bodies[#bodies+1]={id=e.id,native_id=e.native_id,kind=e.state.kind,dimension=e.state.dimension,phase=e.phase,
    source_epoch=protocol.source_epoch,body_epoch=epoch,actor_name=e.actor:GetFullName(),region_id=e.scene.region_id,origin=e.scene.origin,scopes=scopes}
  end end
  local projectiles=J.array();for _,p in pairs(M.projectiles)do projectiles[#projectiles+1]=p end
  M.revision=M.revision+1;write('pal-state.json',{v=1,t='entity_snapshot',authority='pal_server',session=session,epoch=epoch,revision=M.revision,unix=now(),entities=rows,food=food,bodies=bodies,projectiles=projectiles})
 end
 function M.tick()
  assert(IsInGameThread(),'Entity tick must run on game thread')
  if not M.running then
   if M.stop_requested and pcall(current_authority,gs)then retirements()end
   return M.status()
  end
  local ok,why=pcall(function()
   current_authority(gs)
   M.ticks=M.ticks+1;if food_native then food_native.tick()end
   local q=read('mc-state.json')
   if q and q.session==session and P.finite(q.unix)and now()-q.unix<=3 and now()-q.unix>=-5 then
    local changed,new_epoch=protocol.snapshot(q)
    M.scenes={};for _,scene in ipairs(o.views(q))do M.scenes[scene.region_id]=scene end
    M.player_scenes=o.player_views and o.player_views(q)or{}
    if changed then
     if new_epoch then for _,e in pairs(M.bodies)do remove(e,'mc_epoch_changed')end;M.projectiles={};M.hit_attribution={}end
     M.phase='active';local wanted={};M.unprojected={};local mobs={}
     for _,r in ipairs(q.entities)do if r.category=='mob'then mobs[r.id]=r end end
     for _,e in pairs(M.bodies)do if not e.retiring then
      local r=mobs[e.id]
      if r and(r.dimension~=e.state.dimension or not(r.alive or(r.death_time or 0)>0 and(r.death_time or 0)<=20))then remove(e,'mc_entity_retired')end
     end end
     local spawned=0
     for _,r in ipairs(q.entities)do
      if q.ready~=false and r.category=='mob'and(r.alive or(r.death_time or 0)>0 and(r.death_time or 0)<=20)then
       local represented=false
       for id,scene in pairs(M.scenes)do if r.dimension==scene.dim and covered(r,scene)then
        represented=true;local key=r.id..'/'..id;wanted[key]=true;local e=M.bodies[key]
        if not e and r.alive and spawned<4 then e=spawn(r,scene,key);spawned=spawned+1 end
        if e and not e.retiring then update_body(e,r,scene)end
       end end
       if not represented then M.unprojected[r.id]=r.dimension end
      end
     end
     for id,e in pairs(M.bodies)do if not e.retiring and not wanted[id]then
      local r=mobs[e.id];local scene=M.scenes[e.scene.region_id]
      if r and(r.dimension~=e.state.dimension or not(r.alive or(r.death_time or 0)>0 and(r.death_time or 0)<=20))then
       remove(e,'mc_entity_retired')
      elseif r then update_body(e,r,nil)
      elseif q.ready~=false and not q.entity_limit_reached and scene and covered(e.state,scene)then
       e.missing=(e.missing or 0)+1
       if e.missing>2 then remove(e,'mc_entity_missing_in_committed_scene')else suspend(e)end
      else update_body(e,e.state,nil)end
     end end
    end
    M.mc_seen=now() -- A fresh accepted heartbeat is not an entity revision change.
    -- Native construction is asynchronous and must progress even when MC has
    -- no new entity revision. This observes the same handle; never another Spawn.
    if not changed then
     for _,e in pairs(M.bodies)do if not e.retiring then
      local scene=M.scenes[e.scene.region_id]
      if q.ready~=false and scene and e.state.dimension==scene.dim and covered(e.state,scene)then update_body(e,e.state,scene)
      else update_body(e,e.state,nil)end
     end end
    end
    -- A ticket/connection can retire while the MC revision is unchanged. Reconcile
    -- only the visual projections against the current committed scenes on this same tick.
    local projected={}
    for _,r in ipairs(q.entities)do if r.category=='projectile'and r.alive then
     local represented=false
     for id,scene in pairs(M.scenes)do if r.dimension==scene.dim and covered(r,scene)then
      local projection=projectile_projection(r,scene,q)
      if projection then projected[r.id..'/'..id]=projection;represented=true end
     end end
     M.unprojected[r.id]=not represented and r.dimension or nil
    end end
    M.projectiles=projected
   else
    M.scenes={};M.player_scenes={};M.projectiles={}
    for _,e in pairs(M.bodies)do if not e.retiring then update_body(e,e.state,nil)end end
   end
   scan()
   if M.mc_seen and now()-M.mc_seen>3 then M.projectiles={};M.phase='mc_server_stale'end
   retirements()
   -- Reliable journal: scan the IDs from the authority index, not a filesystem shell or client payload.
   local index=read('mc-hits.json')
   if index and index.session==session and index.epoch==protocol.source_epoch then
    for i,id in ipairs(index.ids or{})do if i>32 then break end
     if P.uuid(id)then local hit=read('mc-hit-'..id..'.json');if hit then assert(hit.id==id,'Hit index/file identity mismatch');local result=protocol.hit(hit);M.last_result=result end end
    end
   end
   local meals=read('mc-foods.json')
   if food_protocol and meals and meals.session==session and meals.epoch==protocol.source_epoch then
    for i,id in ipairs(meals.ids or{})do if i>8 then break end
     if P.uuid(id)then local q=read('mc-food-'..id..'.json');if q then assert(q.id==id,'Food index/file mismatch');M.last_food_result=food_protocol.consume(q)end end
    end
   end
  end)
  if not ok then M.phase='runtime_error';M.errors.tick=tostring(why);M.running=false end
  write('pal-status.json',M.status());return M.status()
 end
 function M.reflection_metadata_handles(proof)
  local function verify(object,current_proof)
   assert(IsInGameThread(),'Original entity GameThread required')
   assert(realm and realm:validate(current_proof,current_proof.pc),'Actual entity realm required')
   assert(rawget(_G,'PalCraftEntityAuthority')==M,'Current registered entity owner required')
   current_authority(gs)
   return live(object)and((live(database)and object:GetAddress()==database:GetAddress())
    or(live(manager)and object:GetAddress()==manager:GetAddress()))
  end
  local handles,pending={},{}
  for _,item in ipairs({{'character_manager',manager},{'character_database',database}})do
   if verify(item[2],proof)==true then handles[item[1]]=item[2]
   else pending[item[1]]='original_owner_handle_invalid'end
  end
  return handles,pending,verify
 end
 function M.status()
  local n=0;local bodies=J.array();for id,e in pairs(M.bodies)do n=n+1;bodies[#bodies+1]={id=id,phase=e.phase,species=e.species,actor_name=e.actor and live(e.actor)and e.actor:GetFullName()or nil,pending_reason=e.pending_reason,initialization_stalled=e.initialization_stalled==true,controller_creation_attempted=e.controller_requested==true,render='native_pal_surrogate_pending_mc_model'}end
  local projectile_count=0;for _ in pairs(M.projectiles)do projectile_count=projectile_count+1 end
  return {v=1,t='entity_status',authority='pal_server',running=M.running,phase=M.phase,session=session,epoch=epoch,
   bodies=n,mappings=bodies,projectile_projections=projectile_count,projectile_body_spawns=0,errors=M.errors,confirmed=M.confirmed,pending={mc_models_and_animations=true,native_spawn_and_hooks=M.confirmed.spawns==0,native_despawn_confirmation=M.cleanup_pending or 0},
   unprojected=M.unprojected,applied=protocol.applied,rejected=protocol.rejected,uncertain=protocol.uncertain,suppressed_surrogate_attacks=M.suppressed_surrogate_attacks or 0,
   player_health_authority='pal_server',food_authority='pal_server',mc_food_use=food_native and'paid_vanilla_to_native_processor'or'waiting_verified_mc_food_session',
   food=food_native and food_native.status()or{enabled=o.food_enabled~=false,phase=M.food_phase or'waiting_verified_mc_session',error=food_error},food_ledger=food_protocol and{applied=food_protocol.applied,pending=food_protocol.pending,rejected=food_protocol.rejected}or nil,
   native_combat_frames=combat_frame and combat_frame.status()or{phase='native_combat_frame_runtime_required',old_large_Lua_wrapper_used=false},
   native_entity_frames=native_frames and native_frames.status()or{phase='native_entity_frame_runtime_required',old_large_Lua_wrappers_used=false},
   nonplayer_environment='original_mc_proxy_lava_fire_to_single_native_SlipDamage'}
 end
 function M.stop()
  if combat_frame then combat_frame.stop()end
  assert(IsInGameThread(),'Entity stop must run on game thread');current_authority(gs);M.running=false;M.stop_requested=true
  if food_native then food_native.stop()end
  for _,e in pairs(M.bodies)do remove(e,'entity_owner_stopped')end;M.projectiles={}
  if native_frames then native_frames.stop()end
  retirements();M.phase=M.cleanup_pending>0 and'stop_requested_pending_native_despawn'or'stopped'
  write('pal-status.json',M.status());return M.status()
 end
 return M
end
return E
