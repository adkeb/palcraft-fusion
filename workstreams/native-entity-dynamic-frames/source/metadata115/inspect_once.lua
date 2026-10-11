-- SOURCE ONLY. No registration, timer, RPC/command handler or execution at load.
-- Future authorized sole owner calls run(o) ONCE on its original GameThread.
local M={version=1};local used=false
local function live(x)return x and x:IsValid()end
local function member(object,short_name)
 if not live(object)then return nil end
 local class=object:GetClass();local seen={}
 for _=1,64 do
  if not live(class)then break end
  local at=class:GetAddress();assert(not seen[at],'Class ancestry cycle');seen[at]=true
  local found
  class:ForEachFunction(function(f)
   if live(f)then
    local name=f:GetFullName()
    if name:match('[:.]([^:.]+)$')==short_name then found={object=object,function_object=f,full_name=name};return true end
   end
  end)
  if found then return found end;class=class:GetSuperStruct()
 end
end
function M.run(o)
 assert(not used,'Metadata integration is one-shot');used=true
 assert(IsInGameThread(),'Actual sole owner GameThread required')
 local realm,permissions,P,J=assert(o.realm),assert(o.permissions),assert(o.paths),assert(o.json)
 local proof=assert(realm:current());assert(realm:validate(proof,proof.pc),'Current actual owned realm required')
 local process,epoch=permissions.process();assert(epoch==proof.process_epoch,'Actual process lifecycle differs')
 local root=assert(P.bridge)
 assert(root==P.join('PalCraft-Dev/bridge')..'/','DLL and inspector IO must use same actual owned client bridge')
 local pawn=assert(proof.pawn);assert(realm:same_world(pawn,proof),'Actual player pawn belongs to another world')
 -- K2_GetActorLocation is already used on this actual pawn in the current client
 -- form/travel/main source. This only finds its real UFunction, NEVER calls it.
 local baseline=assert(member(pawn,'K2_GetActorLocation'),'Actual POD baseline UFunction missing')
 local catalog={pod_actor_location=baseline};local pending={}
 -- Names come from frozen112 server entities.lua, lines140/146. Existing handles
 -- come from the registered entity closure, verified before/after inspection.
 -- No FindAllOf/first-match/default
 -- object, new character, guessed address, manager getter or fake UID is used.
 local handles=o.existing_handles or{}
 for _,s in ipairs({{'character_setup','character_database','SetupSaveParameter'},
                    {'character_spawn','character_manager','SpawnNewCharacter'}})do
  local object=handles[s[2]]
  if not live(object)then pending[s[1]]='awaiting_actual_owner_'..s[2]
  else
   local verifier=o.metadata_owner_verifier
   assert(type(verifier)=='function','Actual original entity closure verifier required')
   assert(verifier(object,proof)==true,'Original entity metadata source differs')
   local target=member(object,s[3])
   if target then target.verify_owner=verifier;catalog[s[1]]=target
   else pending[s[1]]='actual_registered_instance_has_no_'..s[3]end
  end
 end
 local inspector=dofile(assert(o.inspector_source_path)).new({json=J,realm=realm,permissions=permissions,
  bridge_root=root,dll_path=root..'PalCraftReflectionInspector-v1.dll',targets=catalog})
 local report={kind='temporary_reflection_metadata_observation',v=1,process_epoch=epoch,
  world_id=proof.world_id,host_uid=proof.host_uid,realm_generation=proof.realm_generation,
  dll_sha256_expected='be0239ac44ac5f022e8cb3ac0ecc34b4b93e78e44a6e7a6855cd2aae7c13a44d',
  target_called=false,unsafe_calls_attempted=false,metadata={},pending_targets=pending,
  baseline_source_reference={method='K2_GetActorLocation',native_vector_components=3,
   native_double_bytes=8,reference_only=true}}
 local ok,why=pcall(function()
  report.metadata.pod_actor_location=inspector.inspect('pod_actor_location')
  local b=report.metadata.pod_actor_location
  -- A bad baseline stops collection; layout_valid is not a parameter repair or
  -- permission to call any target. Preserve the actual observed values as-is.
  if not b.inspected or not b.layout_valid then report.collection='stopped_at_baseline_metadata';return end
  for _,id in ipairs({'character_setup','character_spawn'})do
   if catalog[id]then report.metadata[id]=inspector.inspect(id)end
  end
  assert(IsInGameThread()and realm:validate(proof,proof.pc),'Actual owned context changed during one-shot')
  report.collection='metadata_only_complete_for_available_owner_handles'
 end)
 inspector.stop()
 if not ok then report.collection='metadata_observation_error';report.error=tostring(why)end
 local bytes=J.encode(report);assert(#bytes<=65536,'One-shot metadata output must remain bounded')
 local f=assert(io.open(root..'reflection-inspector-run-once.json','wb'));assert(f:write(bytes));assert(f:close())
 if not ok then return false,report end
 return true,report
end
return M
