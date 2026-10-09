-- v2-compatible static geometry plus actual model-part clips and pot decorations.
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local G=dofile(dir..'model_geometry_v2.lua')
local Animation=dofile(dir..'model_animation.lua')
local M={};local settings,cache={},{}
local function resource(s)return s:find(':',1,true)and s or'minecraft:'..s end
local function asset(kind,id)
 local key=kind..'/'..resource(id):gsub(':','/')..'.json'
 if cache[key]~=nil then return cache[key]~=false and cache[key]or nil end
 local data
 if settings.load_asset then data=settings.load_asset(kind,resource(id))
 else
  local f=io.open(settings.root..key,'rb')
  if f then data=settings.json.decode(f:read('*a'));f:close()end
 end
 cache[key]=data or false;return data
end
function M.configure(value)
 settings=value;cache={}
 if settings.root and settings.root:sub(-1)~='/'then settings.root=settings.root..'/'end
 G.configure(settings)
end
local piston_directions={down={0,-1,0},up={0,1,0},north={0,0,-1},south={0,0,1},west={-1,0,0},east={1,0,0}}
-- PistonHeadRenderer uses the moved model at its original seed position. Only
-- its vertices move; the retracting source's extended base stays at the block.
function M.piston_geometry(block,partial_tick)
 local motion=block.block_entity and block.block_entity.motion
 if not motion or not motion.moved then return nil,'piston_motion_required'end
 local direction=assert(piston_directions[motion.direction],'Piston direction required')
 local previous,current=assert(motion.previous_progress),assert(motion.progress)
 local progress=previous+(current-previous)*math.min(1,math.max(0,partial_tick or 1))
 local amount=motion.extending and progress-1 or 1-progress
 local at=assert(block.at);local sign=motion.extending and 1 or-1
 local seed={at[1]-direction[1]*sign,at[2]-direction[2]*sign,at[3]-direction[3]*sign}
 local moved=motion.moved;local properties=G.properties(moved.properties or moved.state)
 local result={}
 local function append(id,state,position,offset)
  local groups,why,detail=M.geometry(id,state,table.unpack(position))
  if not groups then return nil,why,detail end
  for _,group in ipairs(groups)do
   local copy={};for k,v in pairs(group)do copy[k]=v end
   copy.block_entity='piston';copy.vertices={}
   for i,v in ipairs(group.vertices)do
    local vertex={table.unpack(v)}
    vertex[1]=vertex[1]+offset[1]*100;vertex[2]=vertex[2]-offset[3]*100;vertex[3]=vertex[3]+offset[2]*100
    copy.vertices[i]=vertex
   end
   result[#result+1]=copy
  end
  return true
 end
 local offset={direction[1]*amount,direction[2]*amount,direction[3]*amount}
 local ok,why,detail
 if moved.id=='minecraft:piston_head'and progress<=4 then
  properties.short=progress<=.5
  ok,why,detail=append(moved.id,properties,seed,offset)
 elseif motion.source and not motion.extending then
  local head={facing=assert(properties.facing),type=moved.id=='minecraft:sticky_piston'and'sticky'or'normal',short=progress>=.5}
  ok,why,detail=append('minecraft:piston_head',head,seed,offset)
  if ok then properties.extended=true;ok,why,detail=append(moved.id,properties,at,{0,0,0})end
 else ok,why,detail=append(moved.id,properties,seed,offset)end
 if not ok then return nil,why,detail end
 return result
end
function M.geometry(id,state,x,y,z,options)
 local opts=options or{}
 if id=='minecraft:moving_piston'then return M.piston_geometry(opts.block or{at={x,y,z}},opts.partial_tick)end
 local g,why,unsupported=G.geometry(id,state,x,y,z,opts.occluded and{occluded=opts.occluded}or nil)
 if not g then return nil,why,unsupported end
 local block=asset('states',id)
 local selected=G.select(block,G.properties(state),x,y,z)
 local model=#selected==1 and asset('models',selected[1].model)or nil
 if not model or not model.block_entity then return g end
 local clip=model.animation_clip and asset('animations',model.animation_clip)or nil
 local result={}
 for i,group in ipairs(g)do
  local copy={};for k,v in pairs(group)do copy[k]=v end
  copy.block_entity=model.block_entity;copy.model_id=selected[1].model
  if clip then copy.animation=clip.parts[copy.part];copy.animation_clip=model.animation_clip end
  if model.block_entity=='decorated_pot'and opts.decorations then
   local side=copy.part and copy.part:sub(2);local texture=opts.decorations[side]
   if texture then copy.texture=resource(texture);copy.texture_meta=asset('textures',copy.texture)end
  end
  result[i]=copy
 end
 if clip and type(opts.open_progress)=='number'then
  local spec=selected[1]
  result=Animation.apply(result,clip,opts.open_progress,function(value,point)return G.rotation(value,spec,point)end)
 end
 return result
end
function M.clip(id,state,x,y,z)
 local block=asset('states',id);if not block then return nil end
 local selected=G.select(block,G.properties(state),x,y,z)
 if #selected~=1 then return nil end
 local model=asset('models',selected[1].model)
 return model and model.animation_clip and asset('animations',model.animation_clip)or nil,selected[1]
end
function M.animate(groups,clip,input,spec)
 return Animation.apply(groups,clip,input,spec and function(value,point)return G.rotation(value,spec,point)end or nil)
end
function M.clear_cache()cache={};G.clear_cache()end
M.properties=G.properties;M.rotation=G.rotation;M.lock_uv=G.lock_uv
return M
