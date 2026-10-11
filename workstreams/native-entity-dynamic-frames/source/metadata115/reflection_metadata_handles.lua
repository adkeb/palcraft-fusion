-- SOURCE FRAGMENT inside the original E.new; metadata ownership only.
-- The database may be worldless. It is exactly the already-created closure
-- object, bound through the existing registered entity owner and realm_scope.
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
