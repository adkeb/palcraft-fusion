-- Direct production geometry calls against targeted frozen candidate44 assets.
-- These are bounded source inputs, not captured gameplay or acceptance evidence.
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local root=dir..'../'
local J=dofile(root..'base/client/json.lua')
local old=dofile(root..'base/client/model_geometry_v3.lua')
local fixed=dofile(root..'source/client/model_geometry_v3.lua')
local OldChunk=dofile(root..'base/client/chunk_geometry.lua')
local Chunk=dofile(root..'source/client/chunk_geometry.lua')
local assets=root..'base/assets/models-v4-761ddea057ce/'
old.configure{json=J,root=assets};fixed.configure{json=J,root=assets}
local records={schema=1,source_only=true,actual_gameplay_accepted=false,old={},fixed={},unchanged={},cases={}}
local function state(id,props)
 local keys={};for k in pairs(props or{})do keys[#keys+1]=k end;table.sort(keys)
 local out={};for _,k in ipairs(keys)do out[#out+1]=k..'='..tostring(props[k])end
 return'Block{'..id..'}['..table.concat(out,',')..']'
end
local function block(direction,extending,moved_id,props,source,previous,current)
 local d=Chunk.directions[direction];local amount=extending and current-1 or 1-current
 return{op='upsert',at={5,65,5},id='minecraft:moving_piston',state=state('minecraft:moving_piston',{facing=direction,type='normal'}),
  properties={facing=direction,type='normal'},visible=true,mirror=true,render_kind='moving_block',
  solid=true,boxes={{-.5,0,0,.5,1,1}},fluid={kind='none',empty=true},
  block_entity={id='minecraft:piston',motion={direction=direction,extending=extending,source=source,
   previous_progress=previous,progress=current,offset={d[1]*amount,d[2]*amount,d[3]*amount},
   moved={id=moved_id,state=state(moved_id,props),properties=props}}}}
end
local moving=block('east',true,'minecraft:stone',{},false,0,.5)
local g,why,detail=old.geometry(moving.id,moving.state,5,65,5,{block=moving})
assert(g==nil and why=='special_model_required')
records.old.geometry={reason=why,detail=detail}
local function close(a,b)assert(math.abs(a-b)<1e-7,('Expected %.9f, got %.9f'):format(b,a))end
local function same_groups(actual,expected,offset,start)
 start=start or 0
 for i,group in ipairs(expected)do
  local got=assert(actual[start+i]);assert(got.texture==group.texture and got.alpha_mode==group.alpha_mode and got.tint==group.tint)
  assert(#got.vertices==#group.vertices and #got.indices==#group.indices)
  for j,index in ipairs(group.indices)do assert(got.indices[j]==index)end
  for j,v in ipairs(group.vertices)do
   local a=got.vertices[j];close(a[1],v[1]+offset[1]*100);close(a[2],v[2]-offset[3]*100);close(a[3],v[3]+offset[2]*100)
   for k=4,8 do close(a[k],v[k])end
  end
 end
end
local function case(b)
 local m=b.block_entity.motion;local d=Chunk.directions[m.direction];local sign=m.extending and 1 or-1
 local seed={b.at[1]-d[1]*sign,b.at[2]-d[2]*sign,b.at[3]-d[3]*sign}
 local topology
 for _,partial in ipairs{0,.25,.5,.75,1}do
  local progress=m.previous_progress+(m.progress-m.previous_progress)*partial
  local amount=m.extending and progress-1 or 1-progress
  local offset={d[1]*amount,d[2]*amount,d[3]*amount}
  local actual=assert(fixed.geometry(b.id,b.state,5,65,5,{block=b,partial_tick=partial}))
  assert(#actual>0)
  local shape={};for _,group in ipairs(actual)do
   assert(group.block_entity=='piston');shape[#shape+1]={group.texture,#group.vertices,#group.indices}
  end
  if topology then assert(Chunk.stable(shape)==topology,'Native update topology changed')else topology=Chunk.stable(shape)end
  local props={};for k,v in pairs(m.moved.properties)do props[k]=v end
  if m.moved.id=='minecraft:piston_head'then
   props.short=progress<=.5
   local expected=assert(fixed.geometry(m.moved.id,props,table.unpack(seed)))
   assert(#actual==#expected);same_groups(actual,expected,offset)
  elseif m.source and not m.extending then
   local head={facing=props.facing,type=m.moved.id=='minecraft:sticky_piston'and'sticky'or'normal',short=progress>=.5}
   local expected=assert(fixed.geometry('minecraft:piston_head',head,table.unpack(seed)))
   same_groups(actual,expected,offset)
   props.extended=true;local base=assert(fixed.geometry(m.moved.id,props,table.unpack(b.at)))
   assert(#actual==#expected+#base);same_groups(actual,base,{0,0,0},#expected)
  else
   local expected=assert(fixed.geometry(m.moved.id,props,table.unpack(seed)))
   assert(#actual==#expected);same_groups(actual,expected,offset)
  end
 end
 records.cases[#records.cases+1]={direction=m.direction,extending=m.extending,source=m.source,moved=m.moved.id,
  previous_progress=m.previous_progress,progress=m.progress,partial_samples=5,topology_stable=true,original_uv_normals_indices_preserved=true}
end
for _,direction in ipairs{'down','up','north','south','west','east'}do
 case(block(direction,true,'minecraft:stone',{},false,0,.5))
 case(block(direction,false,'minecraft:stone',{},false,.5,1))
end
for _,id in ipairs{'minecraft:piston','minecraft:sticky_piston'}do
 for _,range in ipairs{{0,.5},{.5,1}}do
  case(block('east',true,'minecraft:piston_head',{facing='east',type=id=='minecraft:sticky_piston'and'sticky'or'normal',short=false},true,range[1],range[2]))
  case(block('east',false,id,{facing='east',extended=false},true,range[1],range[2]))
 end
end
case(block('east',true,'minecraft:glass',{},false,0,.5))
case(block('south',false,'minecraft:glass',{},false,.5,1))
case(block('east',true,'minecraft:oak_leaves',{distance=7,persistent=false,waterlogged=false},false,0,.5))
case(block('south',false,'minecraft:oak_leaves',{distance=7,persistent=false,waterlogged=false},false,.5,1))
local function finish(fn)
 local c=coroutine.create(fn)
 while true do local ok,result=coroutine.resume(c);assert(ok,result);if coroutine.status(c)=='dead'then return result end end
end
local function packet(chunk_geometry,geometry,b)
 local normalized=chunk_geometry.normalize(b)
 local ch={at={0,64,0},dimension='minecraft:overworld',revision=1,generation=1}
 local tile=chunk_geometry.tile_index(5,65,5,16,4)
 local opts={geometry=geometry}
 local prepared=finish(function()return chunk_geometry.build_tile(opts,ch,tile,function(dim,x,y,z)
  if x==5 and y==65 and z==5 then return normalized end
 end)end)
 return finish(function()return chunk_geometry.assemble(opts,ch,{[tile]=prepared})end)
end
local before=packet(OldChunk,old,moving);local after=packet(Chunk,fixed,moving)
assert(#before.fallbacks==1 and before.requirements.fallbacks and before.fallbacks[1].reason=='special_model_required')
assert(#after.fallbacks==0 and #after.dynamic==1 and after.requirements.dynamic)
assert(Chunk.stable(after.collision_pages)==Chunk.stable(before.collision_pages),'Authoritative collision boxes changed')
records.old.chunk={fallbacks=#before.fallbacks,dynamic=#before.dynamic,requirements=before.requirements}
records.fixed.chunk={fallbacks=#after.fallbacks,dynamic=#after.dynamic,requirements=after.requirements,collision_pages_byte_data_equal=true}
local glass=block('east',true,'minecraft:glass',{},false,0,.5)
local translucent=assert(fixed.geometry(glass.id,glass.state,5,65,5,{block=glass}))
for _,group in ipairs(translucent)do assert(group.alpha_mode=='translucent')end
records.fixed.glass={original_alpha_mode='translucent',groups=#translucent}
local leaves=block('east',true,'minecraft:oak_leaves',{distance=7,persistent=false,waterlogged=false},false,0,.5)
local cutout=assert(fixed.geometry(leaves.id,leaves.state,5,65,5,{block=leaves}))
for _,group in ipairs(cutout)do assert(group.alpha_mode=='cutout'and group.tint==0)end
records.fixed.leaves={original_alpha_mode='cutout',original_tint_index=0,groups=#cutout}
local unchanged={}
for _,id in ipairs{'wheat','carrots','potatoes','beetroots'}do
 local maximum=id=='beetroots'and 3 or 7
 for age=0,maximum do unchanged[#unchanged+1]={'minecraft:'..id,{age=age}}end
end
for _,powered in ipairs{false,true}do unchanged[#unchanged+1]={'minecraft:stone_button',{face='wall',facing='east',powered=powered}}end
for _,lit in ipairs{false,true}do unchanged[#unchanged+1]={'minecraft:redstone_lamp',{lit=lit}}end
for _,open in ipairs{false,true}do unchanged[#unchanged+1]={'minecraft:oak_door',{half='lower',facing='east',hinge='left',open=open}}end
for _,v in ipairs(unchanged)do
 local a=assert(old.geometry(v[1],v[2],5,65,5));local b=assert(fixed.geometry(v[1],v[2],5,65,5,{block={id=v[1]}}))
 assert(#a>0 and Chunk.stable(a)==Chunk.stable(b))
 records.unchanged[#records.unchanged+1]={id=v[1],properties=v[2],geometry_equal=true,groups=#a}
end
records.fixed.piston_cases=#records.cases;records.fixed.geometry_partial_samples=#records.cases*5
records.fixed.non_moving_states_unchanged=#records.unchanged
records.ok=true
local f=assert(io.open(dir..'geometry-result.json','wb'));f:write(J.encode(records));f:close()
print(('ok: %d piston cases / %d interpolation samples; %d crop/redstone/door states unchanged'):format(#records.cases,#records.cases*5,#records.unchanged))
