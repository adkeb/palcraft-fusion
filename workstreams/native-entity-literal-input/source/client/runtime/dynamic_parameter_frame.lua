-- SOURCE ONLY. No timer/RPC or execution at load. The existing owner explicitly
-- opens one synchronous GameThread scope; only its fixed catalog can be called.
local M={version=1};local MAX=512
local K={Opaque=0,Bool=1,Signed=2,Unsigned=3,Real=4,Object=5,Name=6,String=7,Struct=8,Enum=9}
local kinds={BoolProperty=K.Bool,Int8Property=K.Signed,Int16Property=K.Signed,IntProperty=K.Signed,
 Int64Property=K.Signed,ByteProperty=K.Unsigned,UInt16Property=K.Unsigned,UInt32Property=K.Unsigned,
 UInt64Property=K.Unsigned,FloatProperty=K.Real,DoubleProperty=K.Real,ObjectProperty=K.Object,
 NameProperty=K.Name,StrProperty=K.String,StructProperty=K.Struct,EnumProperty=K.Enum}
local target_methods={[1]='K2_GetActorLocation',[2]='SetupSaveParameter',[3]='SpawnNewCharacter'}
local function live(x)return x and x:IsValid()end
local function addr(x)assert(live(x),'Live original metadata handle required');local n=assert(math.tointeger(x:GetAddress()));assert(n>=0x10000 and n%8==0,'Actual aligned metadata pointer required');return n end
local function hex(n)return('0x%x'):format(n)end
local function unhex(text)local s=assert(text:match('^0x(%x+)$'));assert(#s<=16);return assert(math.tointeger(tonumber(s,16)))end
local function short(text)return assert(text:match('[:.]([^:.]+)$'),'Actual reflected short name required')end
local function property_kind(p)local prefix=assert(p:GetFullName():match('^(%S+) '));return kinds[prefix]or K.Opaque end
local function member(t)
 local fn=addr(t.function_object);assert(t.function_object:type()=='UFunction'and t.function_object:GetFullName()==t.full_name,'Actual fixed function changed')
 local class=t.object:GetClass();local seen={};local found=false
 for _=1,64 do
  if not live(class)then break end;local n=addr(class);assert(not seen[n],'Class ancestry cycle');seen[n]=true
  class:ForEachFunction(function(f)if live(f)and addr(f)==fn and f:GetFullName()==t.full_name then found=true;return true end end)
  if found then break end;class=class:GetSuperStruct()
 end
 assert(found,'Actual function is not a member of its registered owner')
end
function M.new(o)
 local J,P,realm,permissions=assert(o.json),assert(o.paths),assert(o.realm),assert(o.permissions)
 assert(type(o.metadata)=='function','Actual current getter metadata provider required')
 local invoke,why=package.loadlib(assert(o.dll_path),'palcraft_dynamic_parameter_frame_v1');assert(invoke,why)
 assert(P.bridge==P.join('PalCraft-Dev/bridge')..'/','Native/Lua must share the actual client bridge')
 local catalog={}
 for id,t in pairs(assert(o.targets))do
  assert(type(id)=='string'and target_methods[t.tag]and short(t.full_name)==target_methods[t.tag],'Fixed source target catalog required')
  assert(t.verify_owner==nil or type(t.verify_owner)=='function','Original owner verifier required')
  catalog[id]={object=t.object,function_object=t.function_object,full_name=t.full_name,tag=t.tag,
   verify_owner=t.verify_owner,output_arguments=t.output_arguments or{},expected_arguments=t.expected_arguments}
 end
 local api={};local active=false;local serial=0;local metadata_cache={}
 local function owned(t,proof)
  assert(IsInGameThread()and realm:validate(proof,proof.pc),'Original owned GameThread realm required')
  if t.verify_owner then assert(t.verify_owner(t.object,proof)==true,'Original closure source retired')
  else assert(realm:same_world(t.object,proof),'Function caller belongs to another world')end
  addr(t.object);member(t)
 end
 function api.run(body)
  assert(not active and IsInGameThread()and type(body)=='function','One synchronous original GameThread scope required')
  local proof=assert(realm:current());assert(realm:validate(proof,proof.pc),'Actual owned realm required')
  local process,epoch=permissions.process();assert(epoch==proof.process_epoch,'Actual process epoch differs')
  local pid=assert(math.tointeger(process.pid));local created=assert(math.tointeger(tonumber(process.process_created_filetime)))
  local world,generation=addr(proof.world),assert(math.tointeger(proof.realm_generation))
  local scope=0;local frames,values={},{};local session={};local request=P.bridge..'dynamic-parameter-frame-request.bin'
  local result=P.bridge..'dynamic-parameter-frame-result.json'
  local function command(action,args,cleanup)
   args=args or{};if not cleanup then
    assert(IsInGameThread()and realm:validate(proof,proof.pc),'Actual frame realm retired')
    local _,now_epoch=permissions.process();assert(now_epoch==epoch,'Actual native process changed')
    for _,f in pairs(frames)do owned(f.target,proof)end
   else assert(IsInGameThread(),'Owned storage cleanup stays on original GameThread')end
   serial=serial+1;assert(serial<0x7fffffffffffffff,'Frame serial exhausted')
   local nodes=args.nodes or{};local payload=args.payload or''
   local chunks={string.pack('<c8I4I4I8I4I4I8I8I8I8I8I8I8I8I4I4I4I4','PALDFM01',1,action,serial,pid,#nodes,
    created,world,generation,scope,args.frame or 0,args.value or 0,args.caller or 0,args.fn or 0,
    args.tag or 0,args.node or 0,args.kind or 0,#payload)}
   for _,n in ipairs(nodes)do chunks[#chunks+1]=string.pack('<I8I4I4I4I4',addr(n.property),n.parent,n.kind,n.role,0)end
   chunks[#chunks+1]=payload;os.remove(result)
   local f=assert(io.open(request,'wb'));assert(f:write(table.concat(chunks)));assert(f:close());invoke()
   local reply_file=assert(io.open(result,'rb'));local bytes=reply_file:read(4097);assert(reply_file:close());os.remove(request)
   assert(bytes and#bytes<=4096,'Bounded native frame result required')
   local r=J.decode(bytes)
   assert(r.kind=='opaque_dynamic_parameter_frame'and r.v==1 and r.request==hex(serial)and r.action==action
    and r.pid==pid and r.process_created_filetime==process.process_created_filetime and r.world==hex(world)
    and r.realm_generation==generation,'Native frame reply lifecycle/identity differs')
   if scope~=0 then assert(r.scope==hex(scope),'Native frame scope differs')end
   assert(r.ok==true,'Native frame rejected: '..tostring(r.stage))
   if not cleanup then assert(IsInGameThread()and realm:validate(proof,proof.pc),'Realm changed during native operation')end
   return r
  end
  local frame_mt,value_mt={},{}
  local function metadata(t,id)
   local key=epoch..':'..generation..':'..hex(world)..':'..hex(addr(t.object))..':'..hex(addr(t.function_object))
   local c=metadata_cache[id]
   if not c or c.key~=key then c={key=key,value=o.metadata(id,t,proof)};metadata_cache[id]=c end
   local m=c.value
   assert(m.kind=='reflection_metadata_only'and m.inspected==true and m.layout_valid==true and m.target_called==false
    and m.pid==pid and m.process_created_filetime==process.process_created_filetime and m.realm_generation==generation
    and m.world==hex(world)and m.caller==hex(addr(t.object))and m['function']==hex(addr(t.function_object))
    and m.function_full_name==t.full_name,'Actual current getter metadata required, not a cached file from another epoch')
   return m
  end
  function session.create(id)
   local t=assert(catalog[id],'Function not in original owner catalog');owned(t,proof);local m=metadata(t,id)
   local f={target=t,nodes={},arguments={},top={},structures={},objects={},called=false,call_attempted=false};local tops={}
   t.function_object:ForEachProperty(function(p)tops[#tops+1]=p end)
   assert(#tops==m.property_count and #tops==#m.properties and #tops==m.num_parms,'Complete actual parameter enumeration required')
   local arg=0;local path_seen={}
   local function add(p,parent,role,depth)
    assert(#f.nodes<MAX and depth<=16,'Reflected frame tree exceeds supported bound')
    local n={property=p,parent=parent,role=role,kind=property_kind(p),name=short(p:GetFullName()),children={}}
    local at=#f.nodes+1;f.nodes[at]=n
    if n.kind==K.Struct and depth<16 then
     local st=p:GetStruct();assert(live(st)and st:GetPropertyAddress()==addr(p),'Actual property-associated UScriptStruct required')
     local sid=addr(st);f.structures[#f.structures+1]=st
     if not path_seen[sid]then
      path_seen[sid]=true
      st:ForEachProperty(function(child)
       local name=short(child:GetFullName());assert(not n.children[name],'Duplicate actual struct field')
       n.children[name]=add(child,at,0,depth+1)
      end)
      path_seen[sid]=nil
     end
    end
    return at
   end
   for i,p in ipairs(tops)do
    local actual=m.properties[i]
    assert(actual.index==i and actual.address==hex(addr(p))and actual.full_name==p:GetFullName(),'Actual native/Lua property order differs')
    local role=1
    if m.return_offset~=0xffff and actual.offset==m.return_offset then role=3
    else arg=arg+1;if t.output_arguments[arg]then role=2 end end
    local n=add(p,0,role,1);f.top[#f.top+1]=n
    if role==3 then assert(not f.return_node,'Multiple actual return parameters');f.return_node=n else f.arguments[arg]=n end
   end
   if t.expected_arguments then assert(arg==t.expected_arguments,'Actual function argument binding remains runtime-required')end
   local r=command(2,{nodes=f.nodes,caller=addr(t.object),fn=addr(t.function_object),tag=t.tag})
   f.id=unhex(r.frame);assert(f.id~=0 and not frames[f.id]);f.parms_size=r.parms_size;f.alignment=r.allocation_alignment
   frames[f.id]=f;return setmetatable(f,frame_mt)
  end
  local function resolve(f,root,path)
   local n=root
   for _,name in ipairs(path or{})do n=assert(f.nodes[n].children[name],'Actual reflected field unavailable: '..name)end
   return n
  end
  local function put(f,n,v,value_token)
   local node=f.nodes[n];local args={frame=f.id,node=n,value=value_token or 0}
   if getmetatable(v)==value_mt then
    assert(not value_token and values[v.id]==v and v.source,'Opaque value belongs to another scope')
    command(6,{frame=f.id,node=n,value=v.id});return
   end
   if node.kind==K.Struct and type(v)=='table'then
    local any=false
    for name,item in pairs(v)do assert(type(name)=='string','Typed struct field name required');put(f,assert(node.children[name],'Actual struct field unavailable: '..name),item,value_token);any=true end
    if any then return end -- All complete storage was already initialized.
    v=nil -- Explicit empty struct uses its fully initialized native default.
   end
   args.kind=node.kind
   if v==nil then
    if node.kind==K.Object then args.payload=string.pack('<I8',0)
    elseif node.kind==K.Opaque or node.kind==K.Struct then args.kind=K.Opaque;args.payload=''
    else error('Explicit nil requires object/initialized non-POD parameter',0)end
   elseif node.kind==K.Bool then assert(type(v)=='boolean');args.payload=string.char(v and 1 or 0)
   elseif node.kind==K.Signed or node.kind==K.Enum then args.kind=K.Signed;args.payload=string.pack('<i8',assert(math.tointeger(v),'Exact signed input required'))
   elseif node.kind==K.Unsigned then local u=assert(math.tointeger(v),'Exact unsigned input required');assert(u>=0);args.payload=string.pack('<I8',u)
   elseif node.kind==K.Real then assert(type(v)=='number'and v==v and math.abs(v)<math.huge);args.payload=string.pack('<d',v)
   elseif node.kind==K.Object then
    assert(live(v)and realm:same_world(v,proof),'Actual same-world UObject input required');f.objects[#f.objects+1]=v;args.payload=string.pack('<I8',addr(v))
   elseif node.kind==K.Name or node.kind==K.String then assert(type(v)=='string'and#v<=2048);args.payload=v
   else error('Non-POD input requires a same-scope opaque value or typed reflected struct',0)end
   local applied=command(3,args)
   if node.kind==K.Name and f.target.tag==2 and n==f.arguments[1]then
    local index=assert(math.tointeger(applied.input_name_comparison_index),'Actual Setup Name index required')
    local number=assert(math.tointeger(applied.input_name_number),'Actual Setup Name number required')
    assert(index>=0 and index<=0xffffffff and number>=0,'Actual Name scalar bounds differ')
    -- Existing SDK0bb Lua owns its FName value/ToString conversion; no cross-DLL
    -- std::wstring/FString return ABI or fabricated wrapper is introduced here.
    f.setup_name={comparison_index=index,number=number,base_text=FName(index):ToString()}
   end
  end
  frame_mt.__index={
   set=function(f,arg,v)assert(frames[f.id]==f and not f.call_attempted);put(f,assert(f.arguments[arg],'Actual argument unavailable'),v);return f end,
   setup_name_input=function(f)
    assert(frames[f.id]==f and not f.call_attempted and f.target.tag==2,'Original uncalled Setup frame required')
    owned(f.target,proof);local name=assert(f.setup_name,'Actual typed Setup Name was not observed')
    return{comparison_index=name.comparison_index,number=name.number,base_text=name.base_text}
   end,
   call=function(f)
    assert(frames[f.id]==f and not f.call_attempted,'Frame invocation is once only');owned(f.target,proof)
    f.call_attempted=true -- Never retry a target after an uncertain file result.
    local r=command(4,{frame=f.id});assert(r.target_called==true,'Actual ProcessEvent result required');f.called=true;return f
   end,
   take=function(f,arg)
    assert(frames[f.id]==f and f.called);local n=arg==nil and f.return_node or f.arguments[arg];assert(n,'Actual output parameter missing')
    local r=command(5,{frame=f.id,node=n});local v={id=unhex(r.value),source=f,node=n};assert(v.id~=0 and not values[v.id]);values[v.id]=v;return setmetatable(v,value_mt)
   end,
   read=function(f,arg)
    assert(frames[f.id]==f and f.called);local n=arg==nil and f.return_node or f.arguments[arg];assert(n,'Actual return/output missing')
    local r=command(7,{frame=f.id,node=n})
    if r.value_kind==K.Bool or r.value_kind==K.Real then return r.scalar end
    if r.value_kind==K.Signed or r.value_kind==K.Unsigned then return assert(r.scalar_decimal)end
    if r.value_kind==K.Object then return assert(r.object_address)end
    error('Use opaque take for this actual output',0)
   end,
   release=function(f)assert(frames[f.id]==f);command(9,{frame=f.id},true);frames[f.id]=nil;f.id=0 end}
  value_mt.__index={
   set=function(v,path,item)assert(values[v.id]==v and type(path)=='table');put(v.source,resolve(v.source,v.node,path),item,v.id);return v end,
   release=function(v)assert(values[v.id]==v);command(8,{value=v.id},true);values[v.id]=nil;v.id=0;v.source=nil end}
  function session.assert_copy_compatible(destination,arg,source,out_arg)
   assert(frames[destination.id]==destination and frames[source.id]==source and not destination.call_attempted and not source.call_attempted,
    'Original uncalled frames required for complete binding precheck')
   command(11,{frame=destination.id,node=assert(destination.arguments[arg]),value=source.id,
    kind=assert(out_arg==nil and source.return_node or source.arguments[out_arg])})
   return true
  end
  function session.resolve_spawn_handle(f)
   assert(frames[f.id]==f and f.called and f.target.tag==3,'Actual Spawn return frame required')
   owned(f.target,proof)
   local returned=f:read();assert(type(returned)=='string'and returned~='0x0','Actual non-null UObject return required')
   local at=unhex(returned);local found
   -- Get genuine old-VM userdata from its existing class lookup, never invent a
   -- wrapper around a raw address. Only this known class is scanned; no dump.
   for _,candidate in ipairs(FindAllOf('PalIndividualCharacterHandle')or{})do
    if live(candidate)and addr(candidate)==at then
     assert(candidate:IsA('/Script/Pal.PalIndividualCharacterHandle'),'Actual return object class differs')
     assert(not found,'Duplicate actual Spawn return object');found=candidate
    end
   end
   owned(f.target,proof);assert(found,'Actual spawned IndividualHandle wrapper unavailable')
   f.objects[#f.objects+1]=found;return found
  end
  active=true
  local started,start=pcall(command,1)
  if not started then active=false;os.remove(request);error(start,0)end
  scope=unhex(start.scope);assert(scope~=0)
  local packed=table.pack(pcall(body,session))
  -- Values are destroyed first, then complete frames, while Lua still roots all
  -- original property/class/object userdata. Cleanup never invokes the target.
  local cleaned,why_cleanup=pcall(command,10,nil,true)
  active=false;os.remove(request)
  if not cleaned then error('Owned frame cleanup failed: '..tostring(why_cleanup),0)end
  frames={};values={}
  if not packed[1]then error(packed[2],0)end
  return table.unpack(packed,2,packed.n)
 end
 return api
end
return M
