-- Executes the original production bootstrap factory, helper.preview, and JSON
-- codecs. Native UObject getters and unused factories are isolated boundaries.
-- No game, actual queue, native DLL, RPC, or filesystem write is available here.
local installed=assert(arg[1])
local bootstrap_path=assert(arg[2])
local expectation=assert(arg[3])
local client=installed..'/PalCraft-Client/Pal/Binaries/Win64/ue4ss/Mods/PalCraftClient/Scripts/'
local server=installed..'/BridgeLab/Pal/Binaries/Win64/ue4ss/Mods/PalLiveBridge/Scripts/'
local load_source=dofile
local client_json=load_source(client..'json.lua')
local dispatcher_json=load_source(server..'json.lua')
assert(client_json~=dispatcher_json,'Test requires two independently loaded actual codec instances')
local Readers=load_source(server..'readers.lua')
local scope={world_directory='00000000000000000000000000000001',pal_uid='00000000-0000-0000-0000-000000000001',
 rpc_root_windows='/isolated-current43/rpc/',exchange_root_windows='/isolated-current43/exchange/',
 durable_dll_windows='/isolated-current43/no-native-DLL',credit_dll_windows='/isolated-current43/no-native-DLL'}
local scope_bytes=client_json.encode(scope)
local captured_json,service_json
local native_calls=0
local function forbid_native()native_calls=native_calls+1;error('Native invocation is unavailable in this isolated test')end
local original_open=io.open
io.open=function(path,mode)
 assert(path=='/isolated-current43/scope.json' and mode=='rb','Unexpected I/O request: '..tostring(path))
 return {read=function()return scope_bytes end,close=function()return true end}
end
local Bootstrap=load_source(bootstrap_path)
dofile=function(path)
 if path:match('/standalone_permissions.lua$')then return {new=function()return {authorize=forbid_native,process=forbid_native}end}
 elseif path:match('/local_realm.lua$')then return {new=function()return {}end}
 elseif path==server..'main.lua'then return {tick=forbid_native}
 elseif path==server..'standalone_service.lua'then return {new=function(o)service_json=o.json;return {}end}
 elseif path==server..'escrow_setup.lua'then return {new=function(o)captured_json=o.json;return {}end}
 end
 return load_source(path)
end
IsInGameThread=function()return true end
local paths={journal=scope.rpc_root_windows,bridge='/isolated-current43/bridge/'}
function paths.join(relative)
 if relative=='.palcraft/standalone/scope.json'then return '/isolated-current43/scope.json'end
 assert(relative=='BridgeLab/Pal/Binaries/Win64/ue4ss/Mods/PalLiveBridge/Scripts')
 return server:gsub('/+$','')
end
Bootstrap.new{json=client_json,paths=paths,client_control={},client_features=function()return nil end}
assert(_G.PalCraftStandaloneBootstrap)
_G.PalCraftStandaloneBootstrap.start_early_boot({},dispatcher_json,Readers)
assert(service_json==dispatcher_json,'Existing service must receive the dispatcher codec')
assert(captured_json,'Actual bootstrap did not construct the helper')
dofile=load_source
io.open=function(path,mode)error('Unexpected I/O during real helper.preview: '..tostring(path))end
local function object(name,methods)
 local o=methods or{}
 function o:IsValid()return true end
 function o:GetFullName()return name end
 return o
end
local world=object('Isolated world',{GetAddress=function()return 123 end})
local game=object('Isolated game state',{ServerSessionId='isolated-source-test',HasAuthority=function()return true end,
 GetWorldSaveDirectoryName=function()return scope.world_directory end})
local pawn=object('Isolated pawn',{K2_GetActorLocation=function()return {X=0,Y=0,Z=0}end})
local guild=object('Isolated guild',{HasGuildPermission=function()return true end,
 GetId=function()return Readers.guid_from_string('00000000-0000-0000-0000-000000000002')end})
local inventory=object('Isolated empty inventory',{CountItemNum64=function()return 0 end})
local tech=object('Isolated unlocked technology',{IsUnlockBuildObject=function()return true end,IsDeniedBuildObject=function()return false end})
local state=object('Isolated player state',{GuildBelongTo=guild,GetInventoryData=function()return inventory end,GetTechnologyData=function()return tech end})
local pc=object('Isolated player controller',{HasAuthority=function()return true end,IsLocalController=function()return true end,
 GetPlayerUId=function()return Readers.guid_from_string(scope.pal_uid)end,GetPalPlayerState=function()return state end,
 GetDefaultPlayerCharacter=function()return pawn end,GetWorld=function()return world end})
local transmitter=object('Isolated owned transmitter',{GetOwner=function()return pc end})
local component=object('Isolated player RPC component',{GetOwner=function()return transmitter end})
transmitter.GetPlayer=function()return component end;pc.Transmitter=transmitter
local options=object('Isolated world options',{GetWorld=function()return world end,OptionWorldSettings={bIsMultiplay=false}})
local function fname(s)return {ToString=function()return s end}end
FName=function(s)return s end
local recipe={bIsInstallOnlyInDoor=false,bIsInstallOnlyHubAround=false,RequiredBuildWorkAmount=1000,
 Material1_Count=15,Material1_Id=fname('Wood'),Material2_Count=5,Material2_Id=fname('Stone'),Material3_Count=0,Material4_Count=0}
local manager=object('Isolated map manager',{GetBuildOperator=function()return {DataMap={GetById=function()return recipe end}}end})
local item_manager=object('Isolated item manager')
FindAllOf=function(class)
 if class=='PalPlayerController'then return {pc}
 elseif class=='PalMapObjectManager'then return {manager}
 elseif class=='PalItemContainerManager'then return {item_manager}
 elseif class=='PalBaseCampModel'or class=='PalMapObjectModel'then return {}
 end
 error('Unexpected native enumeration: '..tostring(class))
end
local system=object('Isolated system library',{IsDedicatedServer=function()return false end,IsStandalone=function()return true end})
local pal=object('Isolated Pal utility',{GetOptionSubsystem=function()return options end,IsMultiplayer=function()return false end,
 GetNetMode=function()return 'NM_Standalone'end})
local gameplay=object('Isolated gameplay library',{GetGameState=function()return game end})
StaticFindObject=function(path)
 if path=='/Script/Engine.Default__KismetSystemLibrary'then return system
 elseif path=='/Script/Pal.Default__PalUtility'then return pal
 elseif path=='/Script/Engine.Default__GameplayStatics'then return gameplay
 end
 error('Unexpected native library: '..tostring(path))
end
local original_getenv=os.getenv
os.getenv=function(name)
 if name=='PALCRAFT_EXCHANGE_ROOT'then return scope.exchange_root_windows end
 return original_getenv(name)
end
local original_loadlib=package.loadlib
package.loadlib=function(path,symbol)
 assert(path==scope.durable_dll_windows and symbol=='palcraft_exchange_commit_v3')
 return forbid_native
end
local Setup=load_source(server..'escrow_setup.lua')
local helper=Setup.new{authority_mode='standalone',world_directory=scope.world_directory,scripts_dir=server,
 root=scope.exchange_root_windows,json=captured_json,readers=Readers,durable_dll=scope.durable_dll_windows,allow_build=true}
local preview=helper.preview(scope.pal_uid)
assert(preview.ok==false and preview.code=='real_carried_material_shortage')
assert(preview.needed.Wood==15 and preview.needed.Stone==5)
local encoded_ok,wire=pcall(dispatcher_json.encode,{id='00000000-0000-0000-0000-000000000003',ok=true,result=preview})
if expectation=='broken'then
 assert(captured_json==client_json and captured_json~=dispatcher_json)
 assert(encoded_ok==false and wire=='JSON: unsupported table metatable',tostring(wire))
elseif expectation=='fixed'then
 assert(captured_json==dispatcher_json)
 assert(encoded_ok==true,tostring(wire))
 local result=dispatcher_json.decode(wire)
 assert(result.result.code=='real_carried_material_shortage' and #result.result.actual.chests==0)
 assert(wire:find('"chests":[]',1,true),'Empty chest list lost its array semantics')
else error('Unknown test expectation')end
assert(native_calls==0)
package.loadlib=original_loadlib;os.getenv=original_getenv;io.open=original_open
print(dispatcher_json.encode({ok=true,expectation=expectation,actual_production_bootstrap_executed=true,
 actual_production_helper_preview_executed=true,actual_production_codecs_executed=true,
 service_uses_dispatcher_codec=service_json==dispatcher_json,helper_uses_dispatcher_codec=captured_json==dispatcher_json,
 result_serializable=encoded_ok,baseline_error=not encoded_ok and wire or nil,
 native_calls=0,actual_queue_touched=false,RPC_called=false,filesystem_writes=false}))
