-- Visual fluid surfaces from world_compat's actual MC corner-height samples.
-- No sampling, propagation, collisions or swimming-state changes occur here.
local M={}
local function append(g,positions,normal,uv,direction)
 local first=#g.vertices
 for i,p in ipairs(positions)do
  g.vertices[#g.vertices+1]={p[1]*100,-p[3]*100,p[2]*100,normal[1],-normal[3],normal[2],uv[i][1],uv[i][2]}
 end
 for _,v in ipairs({0,2,1,0,3,2})do g.indices[#g.indices+1]=first+v end
 g.face_ranges[#g.face_ranges+1]={first_vertex=first,direction=direction}
end
function M.flow_uv(x,z)
 if x==0 and z==0 then return{{0,0},{0,1},{1,1},{1,0}},false end
 local a=math.atan(z,x)-math.pi/2;local s,c=math.sin(a)*.25,math.cos(a)*.25
 return{{.5-c-s,.5-c+s},{.5-c+s,.5+c+s},{.5+c+s,.5+c-s},{.5+c-s,.5-c-s}},true
end
function M.geometry(fluid,options)
 local opts=options or{};local surface=fluid.surface
 if not surface or not surface.corners then return nil,'missing_actual_fluid_surface' end
 local c=surface.corners
 if type(c.north_west)~='number'or type(c.north_east)~='number'or type(c.south_west)~='number'or type(c.south_east)~='number'then
  return nil,'incomplete_actual_fluid_surface'
 end
 local e=surface.visual_epsilon or .001
 local nw,ne,sw,se=c.north_west-e,c.north_east-e,c.south_west-e,c.south_east-e
 local lava=(fluid.kind or''):find('lava',1,true)~=nil
 local prefix=lava and'lava'or'water'
 local flow=fluid.flow or{0,0,0};local uv,moving=M.flow_uv(flow[1],flow[3])
 local groups={};local alpha=lava and'opaque'or'translucent'
 local function group(texture)
  local g=groups[texture]
  if not g then
   g={texture='minecraft:block/'..texture,alpha_mode=alpha,tint=lava and -1 or 0,tint_role=lava and nil or'water',
    shade=true,light_emission=lava and 15 or 0,part='fluid',collision=false,fluid_visual=true,
    contact_height=surface.contact_height,unknown_corners=surface.unknown,vertices={},indices={},face_ranges={}}
   groups[texture]=g
  end
  return g
 end
 -- Caller may suppress only faces proven hidden by vanilla fluid/shape checks.
 if opts.top_visible~=false then
  append(group(prefix..(moving and'_flow'or'_still')),{{0,nw,0},{0,sw,1},{1,se,1},{1,ne,0}},{0,1,0},uv,'up')
 end
 if opts.bottom_visible==true then
  append(group(prefix..'_still'),{{0,e,1},{0,e,0},{1,e,0},{1,e,1}},{0,-1,0},{{0,0},{0,1},{1,1},{1,0}},'down')
 end
 local sides={
  north={a={1,ne,e},b={0,nw,e},normal={0,0,-1}},
  south={a={0,sw,1-e},b={1,se,1-e},normal={0,0,1}},
  west={a={e,nw,0},b={e,sw,1},normal={-1,0,0}},
  east={a={1-e,se,1},b={1-e,ne,0},normal={1,0,0}}}
 for name,s in pairs(sides)do
  local side=opts.sides and opts.sides[name]
  if side and side.visible==true then
   local bottom=side.bottom_height or e
   local positions={s.a,{s.a[1],bottom,s.a[3]},{s.b[1],bottom,s.b[3]},s.b}
   local sideUV={{0,(1-s.a[2])*.5},{0,.5},{.5,.5},{.5,(1-s.b[2])*.5}}
   append(group(side.overlay and not lava and'water_overlay'or prefix..'_flow'),positions,s.normal,sideUV,name)
  end
 end
 local result={};for _,g in pairs(groups)do result[#result+1]=g end
 table.sort(result,function(a,b)return a.texture<b.texture end)
 return result
end
return M
