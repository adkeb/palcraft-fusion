-- Engine-independent protocol and attempt-once combat journal. Clients cannot be an authority.
local P={VERSION=1,MAX_ENTITIES=512,MAX_DAMAGE=10000}
function P.uuid(s)return type(s)=='string'and #s==36 and s:match('^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$')~=nil and s==s:lower()end
function P.token(s)return type(s)=='string'and #s>0 and #s<=128 and not s:find('[^%w_.:%-]')end
function P.entity_id(s)
 if type(s)~='string'then return false end
 if s:sub(1,3)=='mc:'then return P.uuid(s:sub(4))end
 if s:sub(1,4)=='pal:'then local a,b=s:sub(5):match('^([^/]+)/([^/]+)$');return P.uuid(a)and P.uuid(b)end
 return false
end
function P.finite(n)return type(n)=='number'and n==n and n~=math.huge and n~=-math.huge end
local function safe(q,k)assert(P.token(q[k]),'Invalid '..k);return q[k]end
function P.validate_hit(q,session,epoch,source_epoch,authority,mc_epoch)
 assert(type(q)=='table'and q.v==1 and q.t=='entity_damage'and q.authority==authority,'Invalid authority envelope')
 assert(P.uuid(q.id),'Invalid event ID')
 assert(safe(q,'session')==session,'Stale session')
 assert(safe(q,'target_epoch')==epoch,'Stale target epoch')
 assert(safe(q,'source_epoch')==source_epoch,'Stale source epoch')
 assert(P.entity_id(q.source)and P.entity_id(q.target),'Invalid entity ID')
 assert(authority~='mc_server'or(q.source:sub(1,3)=='mc:'and q.target:sub(1,4)=='pal:'),'Wrong authority direction')
 assert(P.finite(q.amount)and q.amount<=P.MAX_DAMAGE and(q.amount>0 or(q.effect_only==true and q.amount==0)),'Invalid damage')
 if q.anonymous_contact~=nil then
  assert(q.anonymous_contact==true and authority=='mc_server'and q.mc_epoch==mc_epoch,'Anonymous contact MC authority changed')
  assert(q.contact_authority=='vanilla_server_hurt'and q.contact_dimension==q.dimension and not q.source_player,'Actual anonymous vanilla hurt required')
  assert(P.entity_id(q.contact_target_entity)and q.contact_target_entity:sub(1,3)=='mc:','Actual contact target required')
  assert(type(q.explosion_damage)=='boolean','Actual vanilla explosion tag required')
  assert(q.direct_entity~=nil or q.explosion_damage,'Anonymous contact must be an ownerless projectile or real explosion')
  if q.direct_entity then assert(q.projectile_owner_present==false and q.projectile_owner_loaded==false,'An unavailable real owner cannot become anonymous')end
  for _,id in pairs({q.anonymous_direct_entity,q.anonymous_cause_entity})do assert(P.entity_id(id)and id:sub(1,3)=='mc:','Actual anonymous source identity changed')end
  if q.direct_entity then assert(q.source==q.anonymous_direct_entity and q.anonymous_direct_entity==q.direct_entity,'Ownerless projectile direct source changed')
  elseif q.anonymous_cause_entity then assert(q.explosion_damage and q.source==q.anonymous_cause_entity,'Actual explosion cause changed')
  elseif q.anonymous_direct_entity then assert(q.explosion_damage and q.source==q.anonymous_direct_entity,'Actual explosion direct fallback changed')
  else assert(q.source==q.contact_target_entity and q.explosion_damage,'Source-free explosion scope changed')end
  for _,k in ipairs({'contact_x','contact_y','contact_z'})do assert(P.finite(q[k]),'Anonymous contact position unavailable')end
  if q.target_player_session then assert(q.target_player_session.mc_uuid==q.contact_target_entity:sub(4)and q.target_player_session.mc_epoch==q.mc_epoch,'Actual target player contact scope changed')end
 end
 if q.effects~=nil or q.fire_ticks~=nil or q.effect_only~=nil then
  assert(authority=='mc_server'and q.mc_epoch==mc_epoch,'Effect source MC epoch changed')
  assert(q.effect_origin==(q.effect_only and'vanilla_server_post_hit'or'vanilla_server_contact'),'Actual vanilla effect origin required')
  assert(type(q.dimension)=='string'and #q.dimension>0 and #q.dimension<=128,'Effect dimension required')
  assert(type(q.effects)=='table'and #q.effects<=64,'Complete bounded combat effects required')
  local count=0;for k in pairs(q.effects)do assert(type(k)=='number'and k%1==0 and k>=1 and k<=#q.effects,'Invalid effect array key');count=count+1 end
  assert(count==#q.effects,'Effect array gap')
  for _,e in ipairs(q.effects)do
   assert(type(e)=='table'and type(e.id)=='string'and #e.id>0 and #e.id<=128 and not e.id:find('[^%w_:./%-]'),'Invalid actual effect ID')
   assert(P.finite(e.duration_ticks)and e.duration_ticks%1==0 and e.duration_ticks>=-1 and e.duration_ticks<=2147483647,'Invalid actual effect duration')
   assert(P.finite(e.amplifier)and e.amplifier%1==0 and e.amplifier>=0 and e.amplifier<=255,'Invalid actual effect amplifier')
   for _,k in ipairs({'ambient','particles','icon'})do assert(type(e[k])=='boolean','Invalid actual effect '..k)end
  end
  assert(P.finite(q.fire_ticks)and q.fire_ticks%1==0 and q.fire_ticks>=0 and q.fire_ticks<=2147483647,'Invalid actual ignition duration')
  if q.effect_only then assert(q.amount==0 and P.uuid(q.parent_hit)and q.parent_hit~=q.id and(#q.effects>0 or q.fire_ticks>0),'Actual primary contact required')
  else assert(q.parent_hit==nil,'Primary damage cannot bind another hit')end
 end
 assert(type(q.kind)=='string'and #q.kind<=96 and #q.kind>0 and not q.kind:find('[^%w_:./%-]'),'Invalid damage kind')
 if q.direct_entity~=nil then
  assert(authority=='mc_server'and P.entity_id(q.direct_entity)and q.direct_entity:sub(1,3)=='mc:','Actual MC direct projectile required')
  assert(P.token(q.mc_epoch)and q.mc_epoch==mc_epoch and q.contact_authority=='vanilla_server_hurt'and q.contact_dimension==q.dimension,'Projectile contact authority changed')
  assert(type(q.direct_kind)=='string'and #q.direct_kind<=128,'Projectile kind unavailable')
  assert(type(q.projectile_owner_present)=='boolean'and type(q.projectile_owner_loaded)=='boolean','Projectile owner state unavailable')
  if q.projectile_owner_present then
   assert(P.entity_id(q.projectile_owner)and q.projectile_owner==q.source,'Projectile owner attribution changed')
  else assert(q.projectile_owner==nil and q.source==q.direct_entity and not q.source_player,'Ownerless projectile attribution changed')end
  -- A real but unloaded owner is availability evidence, not native authorization.
  -- apply records the explicit held receipt before resolving an attacker or mutating native HP.
  for _,k in ipairs({'contact_x','contact_y','contact_z'})do assert(P.finite(q[k]),'Invalid projectile contact position')end
  if q.source_player then assert(q.player_session and q.player_session.mc_epoch==q.mc_epoch,'Projectile player MC epoch changed')end
 end
 return true
end
-- Include all combat semantics; reusing an ID for a different attacker/amount is a conflict, not another hit.
local function effect_fingerprint(q)
 local fields={tostring(q.effect_only==true),tostring(q.parent_hit or''),tostring(q.fire_ticks or 0),tostring(q.effect_origin or'')}
 for _,e in ipairs(q.effects or{})do
  for _,k in ipairs({'id','duration_ticks','amplifier','ambient','particles','icon'})do fields[#fields+1]=tostring(e[k])end
 end
 return table.concat(fields,';')
end
function P.fingerprint(q)
 local original=table.concat({tostring(q.session),tostring(q.target_epoch),tostring(q.source_epoch),tostring(q.target),tostring(q.source),P.finite(q.amount)and('%.17g'):format(q.amount)or tostring(q.amount),tostring(q.kind),
  tostring(q.environment==true),tostring(q.source_player==true),tostring(q.source_proxy==true),q.player_session and tostring(q.player_session.session_id)or'',
  q.player_session and tostring(q.player_session.generation)or'',q.player_session and tostring(q.player_session.mc_uuid)or'',
  q.player_session and tostring(q.player_session.pal_uid)or'',q.player_session and tostring(q.player_session.world_id)or'',
  q.player_session and tostring(q.player_session.server_session_id)or'',q.player_session and tostring(q.player_session.mc_epoch)or'',
  tostring(q.dimension or''),tostring(q.mc_epoch or''),tostring(q.direct_entity or''),tostring(q.direct_kind or''),
  tostring(q.projectile_owner_present),tostring(q.projectile_owner_loaded),tostring(q.projectile_owner or''),tostring(q.contact_dimension or''),tostring(q.contact_authority or''),
  tostring(q.contact_x or''),tostring(q.contact_y or''),tostring(q.contact_z or''),effect_fingerprint(q)},'|')
 if not q.anonymous_contact then return original end -- Keep every existing contact/WAL fingerprint unchanged.
 local b=q.target_player_session or{}
 return original..'|anonymous_contact|'..table.concat({tostring(q.explosion_damage),tostring(q.contact_target_entity),tostring(q.anonymous_direct_entity or''),tostring(q.anonymous_cause_entity or''),
  tostring(b.mc_uuid or''),tostring(b.pal_uid or''),tostring(b.world_id or''),tostring(b.server_session_id or''),tostring(b.session_id or''),tostring(b.generation or''),tostring(b.mc_epoch or'')},'|')
end
function P.validate_snapshot(q,session,now)
 assert(type(q)=='table'and q.v==1 and q.t=='entity_snapshot'and q.authority=='mc_server','Invalid MC authority snapshot')
 assert(safe(q,'session')==session and P.token(q.epoch),'Stale MC session')
 assert(P.finite(q.unix)and now-q.unix<=3 and now-q.unix>=-5,'Stale MC snapshot')
 assert(type(q.revision)=='number'and q.revision>=0 and q.revision%1==0,'Invalid revision')
 assert(type(q.entities)=='table'and #q.entities<=P.MAX_ENTITIES,'Entity limit')
 local seen={}
 for _,r in ipairs(q.entities)do
  assert(P.entity_id(r.id)and r.id:sub(1,3)=='mc:'and not seen[r.id],'Invalid or duplicate MC identity');seen[r.id]=true
  assert(type(r.kind)=='string'and #r.kind<=128,'Invalid entity kind')
  for _,k in ipairs({'x','y','z','yaw','width','height'})do assert(P.finite(r[k]),'Invalid '..k)end
  assert(math.abs(r.x)<=29999900 and math.abs(r.z)<=29999900 and math.abs(r.y)<=100000,'Entity outside bridge bounds')
  assert(r.width>0 and r.width<=64 and r.height>0 and r.height<=64,'Invalid entity dimensions')
  if r.category=='mob'then assert(P.finite(r.hp)and P.finite(r.max_hp)and r.hp>=0 and r.max_hp>0,'Invalid health')end
  if r.category=='projectile'then
   assert(r.uuid==r.id:sub(4)and r.source_epoch==q.epoch and P.token(q.mc_epoch)and r.mc_epoch==q.mc_epoch,'Projectile UUID or MC epoch changed')
   assert(r.damage_authority=='mc_server'and r.visual_only==true,'Projectile cannot acquire Pal damage authority')
   assert(type(r.dimension)=='string'and #r.dimension>0 and #r.dimension<=128,'Projectile dimension unavailable')
   if r.owner~=nil then assert(P.entity_id(r.owner)and r.owner:sub(1,3)=='mc:','Actual projectile owner required')end
   for _,k in ipairs({'pitch','vx','vy','vz'})do assert(P.finite(r[k]),'Invalid projectile '..k)end
   assert(type(r.view_scopes)=='table'and #r.view_scopes<=P.MAX_ENTITIES,'Projectile views unavailable')
   for _,v in ipairs(r.view_scopes)do
    assert(P.uuid(v.mc_uuid)and P.uuid(v.pal_uid)and P.token(v.session_id)and P.token(v.world_session)
     and v.mc_epoch==q.mc_epoch and v.dim==r.dimension and P.finite(v.view)and v.view>=0 and v.view%1==0
     and P.finite(v.generation)and v.generation>=1 and v.generation%1==0,'Invalid projectile view scope')
   end
  end
 end
 return true
end
function P.new(o)
 assert(P.token(o.session)and P.token(o.epoch),'Server authority required')
 assert(type(o.read)=='function'and type(o.write)=='function'and type(o.apply)=='function','Durable storage and native apply required')
 local M={session=o.session,epoch=o.epoch,source_epoch=nil,mc_epoch=nil,revision=-1,applied=0,rejected=0,uncertain=0}
 function M.snapshot(q)
  P.validate_snapshot(q,M.session,o.now())
  if M.source_epoch==q.epoch and M.mc_epoch==q.mc_epoch and q.revision<=M.revision then return false end
  local changed=M.source_epoch~=q.epoch or M.mc_epoch~=q.mc_epoch
  M.source_epoch=q.epoch;M.mc_epoch=q.mc_epoch;M.revision=q.revision
  return true,changed
 end
 function M.hit(q)
  local path='pal-result-'..tostring(q.id)..'.json'
  assert(P.uuid(q.id),'Invalid event path')
  local prior=o.read(path)
  if prior then
   if prior.fingerprint~=P.fingerprint(q)then return {v=1,t='entity_result',id=q.id,ok=false,status='id_conflict'}end
   return prior -- in_flight/native_error stay uncertain forever; no automatic native retry
  end
  local valid,why=pcall(P.validate_hit,q,M.session,M.epoch,M.source_epoch,'mc_server',M.mc_epoch)
  if not valid then
   M.rejected=M.rejected+1
   local r={v=1,t='entity_result',id=q.id,ok=false,status='rejected',error=tostring(why),fingerprint=P.fingerprint(q)}
   o.write(path,r);return r
  end
  if q.effect_only then
   local parent=o.read('pal-result-'..q.parent_hit..'.json')
   if not parent then
    -- No native attempt/receipt exists yet. The existing authority index can
    -- revisit this dependency; an uncertain native call is never retried.
    return{v=1,t='entity_result',id=q.id,ok=false,status='pending_native_primary_contact',native_mutation_attempted=false}
   end
   local original=o.read('mc-hit-'..q.parent_hit..'.json')
   local same=original and not original.effect_only and original.id==q.parent_hit
    and original.session==q.session and original.source_epoch==q.source_epoch and original.target_epoch==q.target_epoch
    and original.mc_epoch==q.mc_epoch and original.dimension==q.dimension and original.source==q.source and original.target==q.target
    and parent.fingerprint==P.fingerprint(original)
   if not same or parent.ok~=true or parent.accepted~=true then
    local held={v=1,t='entity_result',id=q.id,ok=false,status='held_primary_native_damage',fingerprint=P.fingerprint(q),
     parent_hit=q.parent_hit,native_mutation_attempted=false,drop_owner='palworld'}
    o.write(path,held);return held
   end
  end
  local r={v=1,t='entity_result',id=q.id,session=M.session,epoch=M.epoch,ok=false,status='in_flight',fingerprint=P.fingerprint(q),drop_owner='palworld',
   source_epoch=q.source_epoch,target_epoch=q.target_epoch,source=q.source,target=q.target,dimension=q.dimension,mc_epoch=q.mc_epoch}
  if q.direct_entity then
   r.direct_entity=q.direct_entity;r.direct_kind=q.direct_kind;r.projectile_owner=q.projectile_owner
   r.projectile_owner_present=q.projectile_owner_present;r.projectile_owner_loaded=q.projectile_owner_loaded;r.source=q.source;r.target=q.target
   r.dimension=q.dimension;r.mc_epoch=q.mc_epoch;r.contact_authority=q.contact_authority
   r.source_epoch=q.source_epoch;r.contact_x=q.contact_x;r.contact_y=q.contact_y;r.contact_z=q.contact_z
  end
  o.write(path,r) -- durability is mandatory before any native mutation
  local ok,result=pcall(o.apply,q)
  if not ok then r.status='native_error';r.error=tostring(result);M.uncertain=M.uncertain+1
  else
   assert(type(result)=='table','Native result required')
   for k,v in pairs(result)do r[k]=v end
   r.ok=result.ok==true;r.status=result.status or(r.ok and'applied'or'pending_native_confirmation')
   if r.ok then M.applied=M.applied+1 else M.uncertain=M.uncertain+1 end
  end
  o.write(path,r);return r
 end
 return M
end
return P
