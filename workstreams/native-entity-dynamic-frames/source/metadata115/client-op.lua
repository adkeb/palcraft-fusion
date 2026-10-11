-- SOURCE ONLY. Future native97 copies this once to the existing client-op queue.
-- Uses the original GameThread operation dispatcher; no timer or target call.
assert(IsInGameThread(),'Original client GameThread operation required')
local SP=assert(rawget(_G,'PalCraftStandaloneBootstrap'),'Actual standalone owner unavailable')
local permissions=assert(rawget(_G,'PalCraftStandalonePermissions'),'Actual process permissions unavailable')
local realm=assert(SP.local_realm,'Actual standalone realm unavailable')
local proof=assert(realm:current());assert(realm:validate(proof,proof.pc),'Current owned realm required')
local _,epoch=permissions.process();assert(epoch==proof.process_epoch,'Actual process lifecycle differs')

-- Derive the installed client source directory from the real owner, then let
-- its existing paths module verify the configured Windows installation root.
local scripts=assert(SP.scripts_dir):gsub('\\','/'):gsub('/+$','')
local root=assert(scripts:match('^(.*)/BridgeLab/Pal/Binaries/Win64/ue4ss/Mods/PalLiveBridge/Scripts$'),
 'Actual owner scripts directory has an unexpected installation layout')
local client=root..'/PalCraft-Client/Pal/Binaries/Win64/ue4ss/Mods/PalCraftClient/Scripts/'
local P=dofile(client..'runtime/paths.lua')
assert(P.root==P.normalize(root)and P.bridge==SP.bridge_root and P.journal==SP.rpc_root,
 'Actual owner and client paths differ')
local J=dofile(client..'json.lua')
local temporary=P.bridge..'reflection-inspector113/'

-- The current112 worker has no closure-handle export. A later approved source
-- batch can add the paired method without rediscovering or making new objects.
local handles,pending={},{};local verifier
local source='actual_entity_owner_unavailable'
local features=rawget(_G,'PalCraftServerFeatures')
local entry=features and features.composition and features.composition.features
 and features.composition.features.entities
local owner=rawget(_G,'PalCraftEntityAuthority')
if features and features.running==true and entry and owner and entry.instance==owner then
 if type(owner.reflection_metadata_handles)=='function'then
  handles,pending,verifier=owner.reflection_metadata_handles(proof)
  assert(type(handles)=='table'and type(pending)=='table'and type(verifier)=='function','Actual owner handle result required')
  source='existing_entity_owner_closure_export'
 else source='current_entity_owner_has_no_handle_export'end
end

local once=dofile(temporary..'inspect_once.lua')
local ok,report=once.run{json=J,paths=P,realm=realm,permissions=permissions,
 inspector_source_path=temporary..'reflection_inspector.lua',existing_handles=handles,metadata_owner_verifier=verifier}
assert(report.target_called==false and report.unsafe_calls_attempted==false,'Metadata-only result required')
report.operation_success=ok==true
report.owner_handle_source=source
report.owner_handle_pending=pending
report.baseline_only=report.metadata.character_setup==nil and report.metadata.character_spawn==nil
local bytes=J.encode(report);assert(#bytes<=65536,'Temporary operation metadata must remain bounded')
-- Main owns a separate J instance/array metatable. Return encoded JSON text
-- so its original result encoder never walks this module's decoded arrays.
-- inspect_once.lua also writes its original bounded metadata observation file.
return bytes
