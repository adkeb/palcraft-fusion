-- Adapts world_compat's exact MC fluid face-occlusion results to the V4 mesh.
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local Base=dofile(dir..'fluid_geometry.lua')
local M={flow_uv=Base.flow_uv}
local names={'north','south','west','east'}
function M.geometry(fluid,options)
 local source=options or{};local opts={}
 for k,v in pairs(source)do opts[k]=v end
 local surface=fluid.surface
 local visible=surface and surface.face_visibility
 if visible then
  -- Producer supplies true for unknown neighbors; only proven false clips.
  if visible.up==false then opts.top_visible=false
  elseif opts.top_visible==nil then opts.top_visible=visible.up end
  if visible.down==false then opts.bottom_visible=false
  elseif opts.bottom_visible==nil then opts.bottom_visible=visible.down end
  opts.sides={}
  for _,name in ipairs(names)do
   local side={};for k,v in pairs(source.sides and source.sides[name]or{})do side[k]=v end
   if visible[name]==false then side.visible=false
   elseif side.visible==nil then side.visible=visible[name]end
   opts.sides[name]=side
  end
 end
 local groups,why=Base.geometry(fluid,opts)
 if groups then for _,g in ipairs(groups)do
  g.face_visibility=visible
  g.face_unknown=surface and surface.face_unknown
 end end
 return groups,why
end
return M
