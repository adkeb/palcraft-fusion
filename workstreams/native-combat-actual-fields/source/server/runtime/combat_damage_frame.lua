-- Existing entity owner opens one synchronous scope. No old large Lua wrapper,
-- public command, timer or fake DamageInfo table crosses this boundary.
local M={version=1}
local function valid(x)return x and x:IsValid()end
local function hex(x)return('0x%x'):format(assert(math.tointeger(x:GetAddress())))end
local function member(object,name)
 local class=object:GetClass();local seen={}
 for _=1,64 do
  if not valid(class)then break end
  local at=class:GetAddress();assert(not seen[at],'Combat class ancestry cycle');seen[at]=true
  local found
  class:ForEachFunction(function(f)
   if valid(f)and f:GetFullName():match('[:.]([^:.]+)$')==name then
    found={object=object,function_object=f,full_name=f:GetFullName()};return true
   end
  end)
  if found then return found end;class=class:GetSuperStruct()
 end
 error('Original combat utility function unavailable: '..name,0)
end
function M.new(o)
 local J,owner,utility=assert(o.json),assert(o.owner),assert(o.utility)
 local realm,permissions=assert(o.realm),assert(o.permissions)
 local engine,metadata_state;local api={};local stopped=false
 local calls,uncertain,last_error=0,0,nil
 local function current()
  assert(IsInGameThread()and not stopped and rawget(_G,'PalCraftEntityAuthority')==owner,'Original entity combat owner required')
  local proof=assert(realm:current());assert(realm:validate(proof,proof.pc),'Actual combat realm changed')
  local _,epoch=permissions.process();assert(epoch==proof.process_epoch,'Actual combat process changed')
  assert(o.verify_owner(utility,proof)==true,'Original utility closure changed');return proof
 end
 local function initialize()
  local proof=current();local SP=assert(rawget(_G,'PalCraftStandaloneBootstrap'))
  assert(SP.local_realm==realm,'Combat must use original standalone realm')
  local scripts=assert(SP.scripts_dir):gsub('\\','/'):gsub('/+$','')
  local root=assert(scripts:match('^(.*)/BridgeLab/Pal/Binaries/Win64/ue4ss/Mods/PalLiveBridge/Scripts$'))
  local client=root..'/PalCraft-Client/Pal/Binaries/Win64/ue4ss/Mods/PalCraftClient/Scripts/'
  local P=dofile(client..'runtime/paths.lua')
  assert(P.root==P.normalize(root)and P.bridge==SP.bridge_root and P.journal==SP.rpc_root,'Actual native combat paths differ')
  local make=member(utility,'MakeDamageInfo');make.tag=4;make.expected_arguments=1;make.verify_owner=o.verify_owner
  local consume=member(utility,'ProcessDamageAndPlayEffectsByDamageInfo');consume.tag=5;consume.expected_arguments=5;consume.verify_owner=o.verify_owner
  local targets={damage_make=make,damage_consume=consume}
  local process,epoch=permissions.process()
  local key=table.concat({epoch,tostring(proof.realm_generation),hex(proof.world),hex(utility),hex(make.function_object),hex(consume.function_object)},':')
  if not metadata_state or metadata_state.key~=key then
   -- Same paired real getter as entity117, once per actual utility/realm epoch.
   -- A failed initialization is retained; a per-hit retry does not rescan getters.
   metadata_state={key=key,error='Original combat metadata initialization incomplete'}
   local inspector;local ok,value=pcall(function()
    inspector=dofile(client..'runtime/reflection_inspector.lua').new{json=J,realm=realm,permissions=permissions,
     bridge_root=P.bridge,dll_path=P.bridge..'PalCraftReflectionInspector-v1.dll',targets=targets}
    local result={damage_make=inspector.inspect('damage_make'),damage_consume=inspector.inspect('damage_consume')}
    for id,t in pairs(targets)do
     local m=result[id]
     assert(m.inspected==true and m.layout_valid==true and m.target_called==false
      and m.pid==process.pid and m.process_created_filetime==process.process_created_filetime
      and m.realm_generation==proof.realm_generation and m.world==hex(proof.world)
      and m.caller==hex(utility)and m['function']==hex(t.function_object)and m.function_full_name==t.full_name,
      'Actual original combat metadata required')
    end
    return result
   end)
   if inspector then local clean,why=pcall(inspector.stop);if not clean then ok=false;value=why end end
   if not ok then metadata_state.error=tostring(value);error(metadata_state.error,0)end
   metadata_state.value=value;metadata_state.error=nil
  end
  assert(not metadata_state.error,metadata_state.error)
  local function metadata(id,target,actual)
   assert(actual.process_epoch==epoch and actual.realm_generation==proof.realm_generation and hex(actual.world)==hex(proof.world)
    and o.verify_owner(target.object,actual)==true,'Actual combat metadata lifecycle changed')
   return assert(metadata_state.value[id])
  end
  engine=dofile(client..'runtime/combat_parameter_frame.lua').new{json=J,paths=P,realm=realm,permissions=permissions,
   dll_path=P.bridge..'PalCraftDynamicFrame-v1.dll',targets=targets,metadata=metadata}
 end
 function api.process(make,attacker,defender,group)
  local called=false
  local ok,result=pcall(function()
   current();if not engine then initialize()end
   return engine.run(function(session)
    current()
    assert(valid(attacker)and valid(defender),'Actual combat actors unavailable')
    local constructor=session.create('damage_make')
    local consumer=session.create('damage_consume')
    constructor:set(1,make)
    consumer:set(1,attacker):set(2,defender):set(4,true):set(5,0)
    -- Both layouts/inputs and actual struct SameType are checked before any call.
    session.assert_copy_compatible(consumer,3,constructor,nil)
    called=true;constructor:call()
    local info=constructor:take()
    info:set({'AttackerGroupID'},group)
    -- This flag belongs to the actual PalDamageInfo output, not PalMakeDamageInfo.
    info:set({'IgnorePlayerEquipItemDamage'},false)
    consumer:set(3,info) -- Complete native value copy, including all non-POD fields.
    consumer:call();calls=calls+1
    return{constructor_called=true,consumer_called=true,opaque_consumed=true,
     constructor_parms_size=constructor.parms_size,consumer_parms_size=consumer.parms_size}
   end)
  end)
  if not ok then
   last_error=tostring(result);if called then uncertain=uncertain+1 end
   error((called and'Native combat frame outcome uncertain: 'or'Native combat frame runtime required: ')..last_error,0)
  end
  last_error=nil;return result
 end
 function api.status()return{v=1,route='actual_opaque_MakeDamageInfo_to_ProcessDamageAndPlayEffectsByDamageInfo',
  consumer_calls=calls,uncertain=uncertain,error=last_error,old_large_Lua_wrapper_used=false,
  metadata_source=metadata_state and'once_original_utility_owner' or'pending_original_owner',gameplay_verified=false}end
 function api.stop()stopped=true;engine=nil end
 return api
end
return M
