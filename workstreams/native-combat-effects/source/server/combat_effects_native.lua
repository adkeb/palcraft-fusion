-- Actual server StatusComponent API. Incoming MC duration/amplifier are preserved
-- as provenance; unknown EffectValue/GeneralFloat semantics are never guessed.
local N={version=1}
local native={['minecraft:poison']={id=5,name='Poison'},['minecraft:burn']={id=19,name='Burn'}}
local function valid(x)return x and x:IsValid()end
function N.apply(q,target,o)
 assert(IsInGameThread()and valid(target.actor)and target.actor:HasAuthority(),'Actual native effect authority required')
 o.authorize(target.actor)
 local J=assert(o.json);local result=J.array();local requests={};local seen={}
 for _,e in ipairs(q.effects or{})do
  local m=native[e.id]
  if m then
   if not seen[m.id]then seen[m.id]=true;requests[#requests+1]={native=m,source=e}end
  else result[#result+1]={mc_effect=e.id,mc_duration_ticks=e.duration_ticks,mc_amplifier=e.amplifier,
   status='unmapped_native_effect',native_mutation_attempted=false,native_state_observed=false}end
 end
 if(q.fire_ticks or 0)>0 and not seen[19]then requests[#requests+1]={native=native['minecraft:burn'],
  source={id='minecraft:burn',duration_ticks=q.fire_ticks,amplifier=0}}end
 local observed,attempted=0,0
 if #requests>0 then
  local component=target.actor.StatusComponent
  assert(valid(component)and valid(component:GetOwner())and component:GetOwner():GetAddress()==target.actor:GetAddress(),
   'Original target-owned StatusComponent unavailable')
  o.authorize(component)
  for _,r in ipairs(requests)do
   local m,e=r.native,r.source
   local before=component:GetExecutionStatus(m.id)
   local before_remaining=valid(before)and before:GetRemainingTime()or nil
   -- The normal native status engine owns creation, immunity and its duration.
   -- No duration timer/HP/status-map write or client visual simulation is used.
   attempted=attempted+1;component:AddStatus(m.id)
   o.authorize(target.actor)
   local actual=component:GetExecutionStatus(m.id)
   local row={mc_effect=e.id,mc_duration_ticks=e.duration_ticks,mc_amplifier=e.amplifier,
    native_status_id=m.id,native_status=m.name,native_mutation_attempted=true,
    native_parameterization='engine_default',mc_duration_amplifier_equivalent=false,native_state_observed=false}
   if valid(actual)and valid(actual:GetOwner())and actual:GetOwner():GetAddress()==target.actor:GetAddress()and not actual:IsEndStatus()then
    row.native_state_observed=true;row.native_duration=actual:GetDuration();row.native_remaining=actual:GetRemainingTime()
    row.native_changed=not valid(before)or before:GetAddress()~=actual:GetAddress()or row.native_remaining~=before_remaining
    row.status='native_status_present';observed=observed+1
   else row.status='native_status_not_observed' end
   result[#result+1]=row
  end
 end
 return{receipts=result,native_attempts=attempted,native_observed=observed,
  complete=observed==#requests and #result==#requests,parameterization='native_default_status_rules'}
end
return N
