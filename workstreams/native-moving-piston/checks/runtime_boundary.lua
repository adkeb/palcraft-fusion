-- Invoke actual Models.tick and material factory. Native update/transport are
-- observed at their existing Lua boundaries; no Game/native/RPC call is made.
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local root=dir..'../';local client=root..'source/client/'
local J=dofile(client..'json.lua')
local stable=dofile(client..'chunk_geometry.lua').stable
local Geometry=dofile(client..'model_geometry_v3.lua')
Geometry.configure{json=J,root=root..'base/assets/models-v4-761ddea057ce/'}
local Models=dofile(client..'models.lua')
local function upvalue(fn,wanted)
 for i=1,100 do local name,value=debug.getupvalue(fn,i);if not name then break end;if name==wanted then return i,value end end
 error('Missing production upvalue '..wanted)
end
-- Select the same pinned provider3 directly, avoiding all logical Windows IO.
debug.setupvalue(Models.geometry,upvalue(Models.geometry,'Geometry'),Geometry)
local _,animations=upvalue(Models.tick_animations,'block_animations')
local motion={op='upsert',at={5,65,5},id='minecraft:moving_piston',state='Block{minecraft:moving_piston}[facing=east,type=normal]',
 properties={facing='east',type='normal'},visible=true,mirror=true,render_kind='moving_block',
 solid=true,boxes={{-.5,0,0,.5,1,1}},fluid={kind='none',empty=true},block_entity={id='minecraft:piston',motion={
  direction='east',extending=true,source=false,previous_progress=0,progress=.5,offset={-.5,0,0},
  moved={id='minecraft:oak_leaves',state='Block{minecraft:oak_leaves}[distance=7,persistent=false,waterlogged=false]',
   properties={distance='7',persistent='false',waterlogged='false'}}}}}
local updates={};local native_update=Models.update_groups
Models.update_groups=function(actor,groups)updates[#updates+1]={actor=actor,groups=groups}end
animations[1]={actor=1,piston=motion,progress=0,accumulator=0}
Models.tick_animations(.01);assert(math.abs(animations[1].progress-.2)<1e-9)
assert(#updates==1 and updates[1].actor==1)
local expected_first=Geometry.piston_geometry(motion,animations[1].progress)
assert(stable(updates[1].groups)==stable(expected_first),J.encode{actual=updates[1].groups[1].vertices[1],expected=expected_first[1].vertices[1],progress=animations[1].progress})
Models.tick_animations(.04);assert(animations[1].progress==1 and #updates==2)
assert(stable(updates[2].groups)==stable(Geometry.piston_geometry(motion,1)))
Models.tick_animations(.2);assert(#updates==2,'Finished motion replayed')
animations[1]=nil;Models.update_groups=native_update
local record={schema=1,source_only=true,actual_gameplay_accepted=false,
 boundaries={native_update='capture_only_no_engine',transport='capture_only_no_socket',tint_reply='synthetic_contract_RGB_not_MC_evidence'},
 models_tick={elapsed_seconds={.01,.04,.2},partial_after_first=.2,partial_after_second=1,update_calls=2,no_finished_replay=true}}
local World=dofile(client..'world_compat.lua');local world=World.new()
assert(world:ingest{t='blocks',v=2,session='bounded-source-world',seq=1,dim='minecraft:overworld',ops={motion}})
local queries,retries={},{ }
local c={models=Models,world=world,retry_material_block=function(block)retries[#retries+1]=block;return true end}
local pipeline=dofile(client..'native_visual_pipeline.lua').new{models=Models,json=J,bridge_root=root..'unused-material-runtime/'}
local api=dofile(client..'material_live_wiring.lua').attach{companion=c,pipeline=pipeline,models=Models,
 material_options={json=J,bridge_root=root..'unused-material-runtime/',pixel_packages={},request_nonce='bounded-source-proof',
  send_query=function(request)queries[#queries+1]=request;return true end}}
pipeline.bind_material_scope{mc_uuid='00000000-0000-0000-0000-000000000000',world_session='bounded-source-world',dim='minecraft:overworld',view=1}
local groups,pending=Models.geometry(motion.id,motion.state,5,65,5,{block=motion,partial_tick=0})
assert(groups and pending=='actual_block_tint_pending')
for _,group in ipairs(groups)do assert(group.authoritative_block.id=='minecraft:oak_leaves'and group.authoritative_block.x==4)end
pipeline.tick(0,0);assert(#queries==1 and #queries[1].rows==1)
local query=queries[1];local row=query.rows[1]
assert(row.id=='minecraft:oak_leaves'and row.key==motion.block_entity.motion.moved.state and row.x==4 and row.y==65 and row.z==5)
assert(row.properties.distance=='7'and row.properties.persistent=='false'and row.properties.waterlogged=='false')
local reply={t='material_tint',v=1,mc_uuid=query.mc_uuid,world_session=query.world_session,dim=query.dim,view=query.view,
 source='minecraft:material_tint_v1',read_only=true,request_id=query.request_id,
 rows={{id=row.id,key=row.key,x=row.x,y=row.y,z=row.z,tint_source='minecraft:block_tint_source.colorInWorld',tint_colors={['0']=0x35672f}}}}
assert(pipeline.accept_material_tint(reply));assert(#retries==1)
local resumed=retries[1]
assert(resumed.dim=='minecraft:overworld'and resumed.x==5 and resumed.y==65 and resumed.z==5 and resumed.id==motion.id and resumed.state==motion.state)
local colored=assert(Models.geometry(motion.id,motion.state,5,65,5,{block=motion,partial_tick=0}))
for _,group in ipairs(colored)do assert(group.tint_rgb==0x35672f)end
record.material_factory={query=J.decode(J.encode(query)),resume={id=resumed.id,state=resumed.state,dim=resumed.dim,x=resumed.x,y=resumed.y,z=resumed.z},
 moved_state_override_existing_protocol=true,original_seed_sample=true,original_destination_retry=true,synthetic_tint_applied=true}
pipeline.stop(false);assert(Models.geometry~=nil and not pipeline.material_runtime)
record.ok=true
local f=assert(io.open(dir..'runtime-result.json','wb'));f:write(J.encode(record));f:close()
print('ok: actual Models.tick 10ms + 40ms; actual material factory moved-state tint query / destination retry')
