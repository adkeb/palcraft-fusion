-- Two original entity-owner targets only. Existing entity tick owns this adapter;
-- no new timer, RPC target/address command or old large-parameter wrapper fallback.
local M={version=1}
local function live(x)return x and x:IsValid()and not x:GetFullName():find('Default__',1,true)end
local function hex(x)
 assert(live(x),'Original live metadata handle required')
 local n=assert(math.tointeger(x:GetAddress()));assert(n>=0x10000 and n%8==0,'Actual aligned metadata handle required')
 return('0x%x'):format(n)
end
local function member(object,name)
 local class=assert(object:GetClass());local seen={}
 for _=1,64 do
  if not live(class)then break end
  local at=class:GetAddress();assert(not seen[at],'Entity frame class ancestry cycle');seen[at]=true
  local found
  class:ForEachFunction(function(f)
   if live(f)and f:GetFullName():match('[:.]([^:.]+)$')==name then
    found={object=object,function_object=f,full_name=f:GetFullName()};return true
   end
  end)
  if found then return found end;class=class:GetSuperStruct()
 end
 error('Original entity owner function unavailable: '..name,0)
end
local function exists(path)local f=io.open(path,'rb');if not f then return false end;f:close();return true end
function M.new(o)
 local J,owner=assert(o.json),assert(o.owner)
 local realm,permissions=o.realm,o.permissions
 local stopped=false;local engine;local paths;local last_error;local metadata_state;local last_setup
 local requests={};local stats={created=0,runtime_required=0,uncertain=0}
 local api={}
 local function current()
  assert(IsInGameThread()and not stopped,'Original entity GameThread lifecycle required')
  assert(rawget(_G,'PalCraftEntityAuthority')==owner,'Original registered entity owner retired')
  local proof=assert(realm and realm:current(),'Entity dynamic frame actual realm runtime-required')
  assert(realm:validate(proof,proof.pc),'Entity dynamic frame current realm differs')
  local _,epoch=assert(permissions,'Actual entity process permission source required').process()
  assert(epoch==proof.process_epoch,'Entity dynamic frame process epoch differs')
  return proof
 end
 local function initialize()
  local proof=current()
  local SP=assert(rawget(_G,'PalCraftStandaloneBootstrap'),'Original standalone owner runtime-required')
  assert(SP.local_realm==realm,'Entity frame realm must be the original standalone owner')
  local scripts=assert(SP.scripts_dir):gsub('\\','/'):gsub('/+$','')
  local root=assert(scripts:match('^(.*)/BridgeLab/Pal/Binaries/Win64/ue4ss/Mods/PalLiveBridge/Scripts$'),
   'Actual entity owner installation layout differs')
  local client=root..'/PalCraft-Client/Pal/Binaries/Win64/ue4ss/Mods/PalCraftClient/Scripts/'
  local P=dofile(client..'runtime/paths.lua')
  assert(P.root==P.normalize(root)and P.bridge==SP.bridge_root and P.journal==SP.rpc_root
   and P.bridge==o.bridge_root,'Actual entity/native frame paths differ')
  local frame_source=o.frame_source or(client..'runtime/dynamic_parameter_frame.lua')
  local dll=o.dll_path or(P.bridge..'PalCraftDynamicFrame-v1.dll')
  local metadata_path=o.metadata_path or(P.bridge..'reflection-inspector-run-once.json')
  local inspector_source=o.inspector_source or(client..'runtime/reflection_inspector.lua')
  local inspector_dll=o.inspector_dll_path or(P.bridge..'PalCraftReflectionInspector-v1.dll')
  assert(exists(frame_source)and exists(dll),'Actual dynamic frame/source runtime-required')
  local handles,pending,verify=owner.reflection_metadata_handles(proof)
  assert(type(verify)=='function'and live(handles.character_database)and live(handles.character_manager),
   'Original entity manager/database closure runtime-required')
  local setup=member(handles.character_database,'SetupSaveParameter')
  local spawn=member(handles.character_manager,'SpawnNewCharacter')
  setup.tag=2;setup.verify_owner=verify;setup.output_arguments={[4]=true};setup.expected_arguments=4
  spawn.tag=3;spawn.verify_owner=verify;spawn.output_arguments={};spawn.expected_arguments=3
  local targets={character_setup=setup,character_spawn=spawn}
  local process,epoch=permissions.process();assert(epoch==proof.process_epoch,'Entity metadata process differs')
  local key=table.concat({epoch,tostring(proof.realm_generation),hex(proof.world),
   tostring(proof.world_id),tostring(proof.host_uid),tostring(process.pid),tostring(process.process_created_filetime),
   hex(setup.object),hex(setup.function_object),hex(spawn.object),hex(spawn.function_object)},':')
  local function matches(m,t)
   local ok=pcall(function()
    assert(type(m)=='table'and m.kind=='reflection_metadata_only'and m.v==1
     and m.inspected==true and m.layout_valid==true and m.target_called==false
     and m.pid==process.pid and m.process_created_filetime==process.process_created_filetime
     and m.realm_generation==proof.realm_generation and m.world==hex(proof.world)
     and m.caller==hex(t.object)and m['function']==hex(t.function_object)
     and m.function_full_name==t.full_name and t.function_object:type()=='UFunction'
     and t.function_object:GetFullName()==t.full_name and verify(t.object,proof)==true,
     'Current original entity metadata identity required')
    local count=0
    t.function_object:ForEachProperty(function(p)
     count=count+1;assert(count<=256,'Bounded entity metadata properties required')
     local old=assert(m.properties and m.properties[count])
     assert(old.index==count and old.address==hex(p)and old.full_name==p:GetFullName(),
      'Current entity metadata property order differs')
    end)
    assert(count==m.property_count and count==m.num_parms and count==#m.properties,
     'Complete actual entity metadata required')
   end)
   return ok
  end
  if not metadata_state or metadata_state.key~=key then
   -- A current sole-owner report is optional. A normal cold boot obtains the
   -- two original layouts itself, once here, with the existing paired inspector.
   local reused,report=pcall(function()
    local f=assert(io.open(metadata_path,'rb'));local bytes=f:read(65537);f:close()
    assert(bytes and#bytes<=65536,'Bounded current entity metadata required')
    local r=J.decode(bytes)
    assert(r.kind=='temporary_reflection_metadata_observation'and r.v==1
     and r.target_called==false and r.unsafe_calls_attempted==false
     and r.process_epoch==epoch and r.world_id==proof.world_id and r.host_uid==proof.host_uid
     and r.realm_generation==proof.realm_generation,'Another entity metadata lifecycle')
    assert(r.metadata and matches(r.metadata.character_setup,setup)and matches(r.metadata.character_spawn,spawn),
     'Current original Setup/Spawn report incomplete')
    return r.metadata
   end)
   if reused then metadata_state={key=key,value=report,source='current_epoch_owner_report'}
   else
    assert(exists(inspector_source)and exists(inspector_dll),'Owned automatic metadata module runtime-required')
    local inspector
    metadata_state={key=key,source='automatic_original_owner_metadata',error='Original entity metadata initialization incomplete'}
    local collected,value=pcall(function()
     inspector=dofile(inspector_source).new{json=J,realm=realm,permissions=permissions,
      bridge_root=P.bridge,dll_path=inspector_dll,targets=targets}
     local result={};result.character_setup=inspector.inspect('character_setup')
     result.character_spawn=inspector.inspect('character_spawn')
     assert(matches(result.character_setup,setup)and matches(result.character_spawn,spawn),
      'Actual automatic Setup/Spawn layout runtime-required')
     return result
    end)
    if inspector then
     local cleaned,why=pcall(inspector.stop)
     if not cleaned then collected=false;value=why end
    end
    if not collected then metadata_state.error=tostring(value);error(metadata_state.error,0)end
    metadata_state.value=value;metadata_state.error=nil
   end
  end
  assert(not metadata_state.error,metadata_state.error)
  local cached=assert(metadata_state.value)
  local function metadata(id,target,actual)
   assert(actual.process_epoch==epoch and actual.world_id==proof.world_id and actual.host_uid==proof.host_uid
    and actual.realm_generation==proof.realm_generation and hex(actual.world)==hex(proof.world),
    'Cached entity metadata belongs to another lifecycle')
   assert(target.verify_owner(target.object,actual)==true,'Actual entity closure changed before frame metadata')
   -- 116 still validates every actual member/property/layout before a frame call.
   return assert(cached[id],'Fixed actual Setup/Spawn metadata required')
  end
  local Dynamic=dofile(frame_source)
  engine=Dynamic.new{json=J,paths=P,realm=realm,permissions=permissions,dll_path=dll,
   targets=targets,metadata=metadata}
  paths=P;last_error=nil
 end
 function api.spawn_body(request)
  assert(type(request)=='table'and type(request.key)=='string'and request.key~='','Original body/scene request required')
  local old=requests[request.key]
  if old then
   return nil,{phase=old.phase,error=old.error,automatic_retry_forbidden=true}
  end
  local preflight,why=pcall(function()current();if not engine then initialize()end end)
  if not preflight then
   last_error=tostring(why);stats.runtime_required=stats.runtime_required+1
   return nil,{phase='native_entity_frame_runtime_required',error=last_error,target_call_attempted=false}
  end
  local record={phase='preparing_native_entity_frame',body_id=request.body_id,region_id=request.region_id}
  requests[request.key]=record
  local call_attempted=false;local spawn_attempted=false
  local ok,result=pcall(function()
   return engine.run(function(session)
    current()
    local setup=session.create('character_setup')
    setup:set(1,assert(request.species)):set(2,assert(request.level)):set(3,assert(request.zero_guid))
    local bound_name=setup:setup_name_input()
    last_setup={body_id=request.body_id,region_id=request.region_id,phase='inputs_bound',
     requested_species=request.species,requested_level=request.level,actual_name=bound_name,
     target_call_attempted=false} -- Small actual current frame evidence; never taken from cleanup output.
    assert(bound_name.comparison_index==FName(request.species):GetComparisonIndex(),
     'Actual imported Setup CharacterID differs from requested species')
    -- Validate/create the complete Spawn frame and its non-save inputs before
    -- any target call. Actual field/type/argument bindings remain runtime-required.
    local spawn=session.create('character_spawn')
    spawn:set(2,assert(request.spawn_parameters)):set(3,nil)
    session.assert_copy_compatible(spawn,1,setup,4) -- Actual SameType before either target is invoked.
    call_attempted=true;last_setup.target_call_attempted=true;record.phase='setup_call_attempted';setup:call()
    local setup_return=setup:read();last_setup.actual_bool_return=setup_return;last_setup.phase='returned'
    assert(setup_return==true,'Native database rejected original surrogate species')
    local save=setup:take(4)
    save:set({'NickName'},request.nickname):set({'FilteredNickName'},request.nickname):set({'IsPlayer'},false)
    spawn:set(1,save) -- Actual SameType + CopyCompleteValue, never Lua copies of STL/non-POD.
    current();spawn_attempted=true;record.phase='spawn_call_attempted';spawn:call()
    local handle=session.resolve_spawn_handle(spawn)
    assert(live(handle),'Actual dynamic Spawn returned no original IndividualHandle userdata')
    current();return handle
   end)
  end)
  if not ok then
   record.error=tostring(result);last_error=record.error
   if call_attempted then
    record.phase='native_entity_frame_uncertain';record.spawn_call_attempted=spawn_attempted
    stats.uncertain=stats.uncertain+1 -- Do not automatically create another actor after an uncertain call/cleanup/wrap.
   else
    requests[request.key]=nil;record.phase='native_entity_frame_runtime_required'
    stats.runtime_required=stats.runtime_required+1
   end
   return nil,{phase=record.phase,error=record.error,target_call_attempted=call_attempted,
    spawn_call_attempted=spawn_attempted,automatic_retry_forbidden=call_attempted}
  end
  record.phase='created';last_error=nil;stats.created=stats.created+1
  requests[request.key]=nil -- Original M.bodies prevents duplicates; legitimate confirmed despawn/re-entry may create again.
  return result,{phase=record.phase,target_call_attempted=true,spawn_call_attempted=true}
 end
 function api.status()
  return{v=1,phase=stopped and'stopped'or(last_error and'waiting_or_uncertain_native_frame'or(engine and'actual_owner_native_frame_bound'or'native_frame_runtime_required')),
   created=stats.created,uncertain=stats.uncertain,runtime_required=stats.runtime_required,
   error=last_error,old_large_Lua_wrappers_used=false,parameter_bindings_actual_runtime_verified=stats.created>0,
   metadata_source=metadata_state and metadata_state.source,automatic_metadata_initialization=true,
   last_setup=last_setup,
   call_catalog='original_SetupSaveParameter_then_SpawnNewCharacter',arbitrary_address_commands=false}
 end
 function api.stop()
  assert(IsInGameThread(),'Original entity stop GameThread required');stopped=true;engine=nil;paths=nil;metadata_state=nil
  return api.status() -- Uncertain request identity is retained until this real owner lifecycle ends.
 end
 return api
end
return M
