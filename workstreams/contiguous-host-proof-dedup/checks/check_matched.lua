-- Bounded source contract check. No game, native DLL, bridge, credentials or Saved access.
local root=assert(arg[1])
local J=dofile(root..'/checks/dependencies/json.lua')
local R=dofile(root..'/checks/dependencies/readers.lua')
local function read(p)local f=assert(io.open(p,'rb'));local s=f:read('*a');f:close();return s end
local function sum(t)local n=0;for _,v in pairs(t)do n=n+v end;return n end
local function copy(t)local r={};for k,v in pairs(t)do r[k]=v end;return r end
local function fixture(main)
 local calls={realm_current=0,permission=0,scans=0,helpers={},getters={}}
 local function count(t,k)t[k]=(t[k]or 0)+1 end
 local seq=0
 local function obj(name,fields)
  fields=fields or{};seq=seq+1;fields.addr,fields.alive=seq,true
  function fields:IsValid()count(calls.helpers,'IsValid');return self.alive end
  function fields:GetAddress()count(calls.helpers,'GetAddress');return self.addr end
  function fields:GetFullName()count(calls.helpers,'GetFullName');return name end
  return fields
 end
 local function getter(o,name,f)o[name]=function(self,...)count(calls.getters,name);return f(self,...)end end
 local world=obj('World /Game/Pal/Maps/MainWorld_5.MainWorld')
 local guid={A=0x11111111,B=0x11111111,C=0x11111111,D=0x11111111}
 local uid=R.guid_to_string(guid):lower()
 local pc=obj('PalPlayerController /Game/MainWorld.PC',{Player=obj('PalLocalPlayer /Engine/Transient.ContractOnly')})
 local pawn=obj('PalPlayerCharacter /Game/MainWorld.Pawn',{initialized=true});pc.Pawn=pawn
 getter(pc,'IsLocalController',function()return true end);getter(pc,'HasAuthority',function()return true end)
 getter(pc,'GetWorld',function()return world end);getter(pc,'GetPlayerUId',function()return guid end)
 getter(pc,'GetDefaultPlayerCharacter',function(self)return self.Pawn end)
 getter(pawn,'HasAuthority',function()return true end);getter(pawn,'IsInitialized',function(self)return self.initialized end)
 getter(pawn,'GetWorld',function()return world end);getter(pawn,'GetController',function()return pc end)
 local gs=obj('PalGameStateInGame /Game/MainWorld.GS',{ServerSessionId=''})
 getter(gs,'HasAuthority',function()return true end);getter(gs,'GetWorld',function()return world end)
 getter(gs,'GetWorldSaveDirectoryName',function()return'ContractWorld'end)
 local individual=obj('PalIndividualHandle Contract')
 getter(individual,'GetIndividualID',function()return{PlayerUId=guid}end)
 getter(individual,'TryGetIndividualActor',function()return pc.Pawn end)
 local account=obj('PalPlayerAccount Contract',{IndividualHandle=individual})
 local tx=obj('PalNetworkTransmitter /Game/MainWorld.Tx');pc.Transmitter=tx
 getter(tx,'GetOwner',function()return pc end);getter(tx,'GetWorld',function()return world end)
 local component=obj('PalNetworkTransmitterPlayer Contract');getter(component,'GetOwner',function()return tx end)
 getter(tx,'GetPlayer',function()return component end)
 local loaded=obj('PalWorldSaveData Contract')
 local manager=obj('PalSaveGameManager Contract',{WorldSaveDataLoadFailedDirectoryName=''})
 getter(manager,'IsLoadedWorldData',function()return true end);getter(manager,'GetLoadedWorldSaveData',function()return loaded end)
 local options=obj('PalOptionSubsystem Contract',{OptionWorldSettings={bIsMultiplay=false}})
 getter(options,'GetWorld',function()return world end)
 local utility=obj('PalUtility Contract');local system=obj('KismetSystemLibrary Contract')
 local gameplay=obj('GameplayStatics Contract');local gi=obj('PalGameInstance Contract')
 getter(utility,'GetNetMode',function()return'Standalone'end);getter(utility,'IsAllLevelLoaded',function()return true end)
 getter(utility,'IsMultiplayer',function()return false end);getter(utility,'GetOptionSubsystem',function()return options end)
 getter(utility,'GetSaveGameManager',function()return manager end);getter(utility,'GetLocalPlayerController',function()return pc end)
 getter(system,'IsDedicatedServer',function()return false end);getter(system,'IsStandalone',function()return true end)
 getter(gameplay,'GetGameState',function()return gs end);getter(gameplay,'GetGameInstance',function()return gi end)
 getter(gameplay,'GetNumPlayerControllers',function()return 1 end)
 getter(gameplay,'GetNumLocalPlayerControllers',function()return 1 end)
 getter(gameplay,'GetPlayerController',function()return pc end)
 getter(gi,'GetSelectedWorldSaveDirectoryName',function()return'ContractWorld'end)
 local guidlib=obj('KismetGuidLibrary Contract',{count=0})
 getter(guidlib,'NewGuid',function(self)self.count=self.count+1;return{A=self.count,B=1,C=1,D=1}end)
 local objects={PalPlayerController={pc},PalGameStateInGame={gs},PalPlayerAccount={account},PalSaveGameManager={manager}}
 local env=setmetatable({print=function()end,FindAllOf=function(kind)calls.scans=calls.scans+1;return objects[kind]or{}end},{__index=_G})
 local state={permission=true,epoch='contract-only-process'}
 local realm=assert(loadfile(root..'/base/client/runtime/local_realm.lua','t',env))().new{
  readers=R,game_thread=function()return true end,utility=utility,guid_library=guidlib,system_library=system,
  gameplay_statics=gameplay,authorize_world_save=function(c)
   calls.permission=calls.permission+1;if not state.permission then return end
   return{verified=true,source='runtime_owned_loaded_save',world_id=c.world_id,host_uid=c.host_uid,
    world_address=c.world_address,save_manager_address=c.save_manager_address,loaded_save_address=c.loaded_save_address,
    loaded_world_native=true,observation_record_sha256=string.rep('a',64),
    world_save_root='/owned/contract-only/ContractWorld',process_epoch=state.epoch}
  end}
 local current=realm.current;realm.current=function(self)calls.realm_current=calls.realm_current+1;return current(self)end
 local initial=assert(realm:current())
 local identity={server_session_id=initial.server_session_id}
 local config={identity={world_id=initial.world_id,pal_uid=initial.host_uid}}
 -- Execute the exact original production matched function; the network branch is retained.
 local source=assert(read(main):match('(local function matched%(pc,now%).-)\nlocal function read_input'))
 local factory=assert(load('return function(standalone,runtime_config,identity,live,discovered)\n'..source..'\nreturn matched end',
  '@'..main..':matched-original','t',env))()
 local function live(o)return o and o:IsValid()end
 local function discovered(o)return live(o)and not o:GetFullName():find('Default__',1,true)end
 local matched=factory({realm=realm},config,identity,live,discovered)
 local function reset_counts()
  calls.realm_current,calls.permission,calls.scans=0,0,0;calls.helpers={};calls.getters={}
 end
 reset_counts()
 return{realm=realm,matched=matched,pc=pc,pawn=pawn,state=state,calls=calls,reset_counts=reset_counts,obj=obj,
  totals=function()return{realm_current=calls.realm_current,permission=calls.permission,scans=calls.scans,
   helper_calls=sum(calls.helpers),getter_calls=sum(calls.getters),helpers=copy(calls.helpers),getters=copy(calls.getters)}end}
end
local paths={baseline=root..'/base/client/main.lua',candidate=root..'/source/client/main.lua'}
local counts,contexts={},{}
for name,path in pairs(paths)do
 local f=fixture(path);contexts[name]=f;f.realm:begin_frame()
 assert(f.matched(f.pc,0)==true);counts[name]=f.totals()
 assert(f.matched(f.obj('PalPlayerController /Game/MainWorld.OtherPC'),0)==false,'Different actual controller must reject')
 f.realm:end_frame()
end
assert(counts.baseline.realm_current==2 and counts.candidate.realm_current==1)
assert(counts.baseline.permission==1 and counts.candidate.permission==1)
assert(counts.baseline.scans==0 and counts.candidate.scans==0)
local removed={}
for name,n in pairs(counts.baseline.getters)do
 local delta=n-(counts.candidate.getters[name]or 0);if delta~=0 then assert(delta>0);removed[name]=delta end
end
assert(sum(removed)==11,'Only the immediately repeated still_current getters are removed')
for _,f in pairs(contexts)do
 f.state.permission=false;f.reset_counts();f.realm:begin_frame();assert(f.matched(f.pc,0)==false)
 assert(f.calls.permission==1);f.realm:end_frame()
 f.state.permission=true;f.state.epoch='contract-only-new-process';f.reset_counts();f.realm:begin_frame()
 assert(f.matched(f.pc,0)==false,'Old lab identity cannot authorize another process lifecycle')
 assert(f.calls.permission==1);f.realm:end_frame()
end
for _,path in pairs(paths)do
 local f=fixture(path);f.realm:begin_frame();assert(f.realm:current());f.reset_counts();f.pawn.initialized=false
 assert(f.matched(f.pc,0)==false,'Current must recheck changed possession before the pointer comparison')
 assert(f.calls.scans==2,'Original full sampler must reject the uninitialized possessed pawn')
 f.realm:end_frame()
end
print(J.encode{ok=true,synthetic_only=true,targeted_cases=3,counts=counts,removed_getters=removed,
 cases={'exact_original_matched_same_controller_and_other_controller_boundary',
 'next_callback_original_permission_failure_and_changed_process_lifecycle_reject_old_identity',
 'same_callback_possession_change_runs_original_current_and_full_sampler_before_matching'},
 exact_original_realm_unchanged=true,original_matched_function_executed=true,
 original_permission_runtime_invoked=false,actual_game_or_saved_or_probe=false,
 FPS60_or_night15_or_P01_performance_accepted=false})
