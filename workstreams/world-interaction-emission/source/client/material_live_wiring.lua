-- Instantiated by the existing client_world factory before chunk composition.
-- It decorates the selected Models.geometry and the sole visual pipeline tick.
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local Driver=dofile(dir..'material_scene_driver.lua')
local Records=dofile(dir..'runtime/records.lua')
local Directions=dofile(dir..'chunk_geometry.lua').directions
local Fluids=dofile(dir..'fluid_geometry_v2.lua')
local M={version=1}
function M.attach(options)
 local c,p,models=assert(options.companion),assert(options.pipeline),assert(options.models)
 assert(p.add_material_handler and p.tick and p.stop and models.geometry,'Actual native pipeline/geometry required')
 local settings={};for k,v in pairs(options.material_options)do settings[k]=v end
 local pending_scopes={}
 settings.retry_scene=function(scene_key,block)
  assert(c.retry_material_block,'Companion material retry hook required')
  -- A moving model samples tint at its original MC seed, while the existing
  -- scene key still identifies the destination block that must be rebuilt.
  local dim,x,y,z=scene_key:match('^(.*):(-?%d+):(-?%d+):(-?%d+)$')
  x,y,z=tonumber(x),tonumber(y),tonumber(z)
  local original=dim and c.world:get(dim,x,y,z)
  local retry={};for k,v in pairs(block)do retry[k]=v end
  retry.dim=dim;retry.x=x;retry.y=y;retry.z=z
  if original then retry.id=original.id;retry.state=original.state end
  -- A real tint reply can arrive before World END publishes the staged row.
  -- Invalidate existing chunk work; this does not insert a block into World.
  return c.retry_material_block(retry)
 end
 local driver=Driver.new(settings);local raw_geometry=models.geometry;local old_tick,old_stop=p.tick,p.stop
 -- This listener exists before this driver can send its first request. Replies
 -- to older drivers cannot be this driver's work, so start at the current end.
 local tint_input=Records.tail{json=assert(settings.json),
  path=assert(settings.bridge_root):gsub('\\','/'):gsub('/+$','')..'/material-tint-events.ndjson',from_end=true}
 local old_fluid_pages=models.fluid_visual_pages;local fluid_textures={}
 local function fluid_metadata(texture)
  if not fluid_textures[texture]then
   local root=assert(models.status().asset_root,'Actual fluid texture package required')
   local file=assert(io.open(root..'textures/'..texture:gsub(':','/')..'.json','rb'))
   local raw=file:read('*a');file:close();fluid_textures[texture]=assert(settings.json).decode(raw)
  end
  return fluid_textures[texture]
 end
 local old_bind,old_accept=p.bind_material_scope,p.accept_material_tint
 local handler=p.add_material_handler(function(g)return not g.entity_visual and not g.text_plane end,function(ctx,g,root)
  -- Preserve the existing rigid block-entity cutout rule before this handler
  -- returns: lids/locks must not inherit the Foliage wind/WPO candidate.
  local candidate=g
  if g.block_entity and g.alpha_mode=='cutout'then
   candidate={};for k,v in pairs(g)do candidate[k]=v end;candidate.shade=false
  end
  local material,why=driver:resolve(ctx,candidate,root);assert(material,'Material scene pending: '..tostring(why));return material
 end)
 local function geometry(id,state,x,y,z,opts)
  local options={};for k,v in pairs(opts or{})do options[k]=v end
  local scope=driver.scope;local dim=options.dimension or(scope and scope.dim or c.world.dimension)
  -- The chunk builder owns a normalized MC row before World END publication.
  -- Preparing its geometry still leaves visible commit behind the original fence.
  local staged=options.dimension and options.block
  local original=staged or c.world:get(dim,x,y,z)
  if not original or original.id~=id or original.state~=state
   or(staged and(type(original.at)~='table'or original.at[1]~=x or original.at[2]~=y or original.at[3]~=z))then
   return nil,'authoritative_material_block_pending'
  end
  options.block=original
  local fluid=original.fluid;local wet=type(fluid)=='table'and fluid.kind~=nil and fluid.empty~=true and fluid.kind~='none'
  local groups,why,detail
  if original.render_kind=='fluid'and wet then groups={}
  else groups,why,detail=raw_geometry(id,state,x,y,z,options);if not groups then return nil,why,detail end end
  local fluid_pages=false
  if wet then
   assert(fluid.kind=='water'or fluid.kind=='lava','Unsupported actual fluid kind')
   local surface,reason=Fluids.geometry(fluid);if not surface then return nil,reason end
   local combined={};for _,g in ipairs(groups)do combined[#combined+1]=g end
   for _,g in ipairs(surface)do g.texture_meta=fluid_metadata(g.texture);combined[#combined+1]=g end
   groups=combined;fluid_pages=true
  end
  -- MC publishes current block emission separately from baked model faces.
  -- Reuse the existing native emissive-material path; cached geometry stays
  -- shared and exact water/lava pages retain their own fluid emission.
  if original.light~=nil then
   local emitted={}
   for i,g in ipairs(groups)do
    if g.fluid_visual==true then emitted[i]=g
    else
     local copy={};for k,v in pairs(g)do copy[k]=v end
     copy.light_emission=original.light;emitted[i]=copy
    end
   end
   groups=emitted
  end
  local block={id=id,state=state,properties=original.properties,dim=dim,x=x,y=y,z=z}
  local scene_key=('%s:%d:%d:%d'):format(dim,x,y,z)
  if original.render_kind=='moving_block'then
   local motion=assert(original.block_entity.motion);local moved=assert(motion.moved)
   local direction=assert(Directions[motion.direction])
   local sign=motion.extending and 1 or-1
   block.id=moved.id;block.state=moved.state;block.properties=moved.properties
   block.x=x-direction[1]*sign;block.y=y-direction[2]*sign;block.z=z-direction[3]*sign
  end
  if not scope or scope.dim~=dim or scope.world_session~=c.world.session then
   -- Do not send this dimension's tint rows using another view's scope.
   pending_scopes[scene_key]={world_session=c.world.session,block=block}
   local pending={}
   for i,g in ipairs(groups)do
    local copy={};for k,v in pairs(g)do copy[k]=v end
    copy.authoritative_block=block;copy.material_pending=(g.tint or-1)>=0 or g.tint_role=='water'or nil
    pending[i]=copy
   end
   return pending,'material_scope_pending',detail,fluid_pages
  end
  pending_scopes[scene_key]=nil
  local colored,pending=driver:prepare(scene_key,block,groups)
  return colored,pending,detail,fluid_pages
 end
 models.geometry=geometry
 models.fluid_visual_pages=true -- The exact reducer fluid surfaces now use the same native mesh pages.
 p.bind_material_scope=function(scope)
  local changed=driver:bind_material_scope(scope)
  for scene_key,entry in pairs(pending_scopes)do
   if entry.world_session~=scope.world_session then pending_scopes[scene_key]=nil
   elseif entry.block.dim==scope.dim then
    pending_scopes[scene_key]=nil
    assert(settings.retry_scene(scene_key,entry.block)~=false,'Pending material scope retry failed')
   end
  end
  return changed
 end
 p.accept_material_tint=function(reply)return driver:accept_material_tint(reply)end
 p.tick=function(delta,seconds)
  -- Consume small authenticated control replies before the unchanged expiry
  -- check; they do not wait behind target-world block/snapshot bytes.
  tint_input.poll(function(reply)
   local accepted,reason=driver:accept_material_tint(reply)
   c.material_reply_status={request_id=reply.request_id,accepted=accepted,reason=reason}
  end,64)
  local ok,why=driver:tick(seconds);p.material_runtime_reason=ok and nil or why;return old_tick(delta,seconds)
 end
 local stopped=false
 local function detach()
  if stopped then return true end;stopped=true
  if models.geometry==geometry then models.geometry=raw_geometry end
  models.fluid_visual_pages=old_fluid_pages
  assert(p.remove_material_handler,'Native material handler removal hook required');p.remove_material_handler(handler)
  driver:reset();pending_scopes={};p.tick=old_tick;p.stop=old_stop;p.bind_material_scope=old_bind;p.accept_material_tint=old_accept;p.material_runtime=nil;return true
 end
 p.stop=function(context_alive)detach();return old_stop(context_alive)end
 local api={driver=driver,bind_material_scope=function(scope)return p.bind_material_scope(scope)end,stop=detach,status=function()return driver:status()end}
 p.material_runtime=api;return api
end
return M
