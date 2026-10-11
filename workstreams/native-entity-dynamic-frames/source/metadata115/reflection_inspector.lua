-- SOURCE ONLY: not registered, loaded or invoked in any current package.
-- A trusted runtime owner supplies a fixed catalog of actual live object/function
-- handles. There is no command/RPC route, caller pointer argument or target call.
local M={version=1};local MAX=256
local function live(x)return x and x:IsValid()end
local function address(x)
 assert(live(x),'Live metadata object required')
 local n=assert(math.tointeger(x:GetAddress()));assert(n>=0x10000 and n%8==0,'Aligned metadata pointer required');return n
end
local function hex(n)return('0x%x'):format(n)end
local function write(path,bytes)local f=assert(io.open(path,'wb'));assert(f:write(bytes));assert(f:close())end
local function read(path)
 local f=assert(io.open(path,'rb'));local bytes=f:read(65537);f:close();assert(bytes and#bytes<=65536,'Bounded inspector metadata required');return bytes
end
function M.new(o)
 local J,realm,permissions=assert(o.json),assert(o.realm),assert(o.permissions)
 assert(type(o.bridge_root)=='string'and type(o.targets)=='table','Owned bridge path and fixed target catalog required')
 local root=o.bridge_root;assert(root:match('[/\\]$'),'Owned bridge root needs trailing separator')
 local invoke,why=package.loadlib(assert(o.dll_path),'palcraft_reflection_metadata_inspect_v1');assert(invoke,why)
 local catalog={}
 for id,t in pairs(o.targets)do
  assert(type(id)=='string'and not catalog[id]and t.object and t.function_object and type(t.full_name)=='string','Actual fixed metadata target required')
  assert(t.verify_owner==nil or type(t.verify_owner)=='function','Actual metadata owner verifier required')
  catalog[id]={object=t.object,function_object=t.function_object,full_name=t.full_name,verify_owner=t.verify_owner}
 end
 local serial,busy,stopped=0,false,false;local api={}
 function api.inspect(id)
  assert(not busy and not stopped,'Inspector is busy/stopped')
  assert(IsInGameThread(),'Actual GameThread required')
  local t=assert(catalog[id],'Metadata target not registered by owner')
  local proof=assert(realm:current());assert(proof.mode=='standalone'and realm:validate(proof,proof.pc),'Current actual owned game epoch required')
  local process,epoch=permissions.process();assert(epoch==proof.process_epoch,'Current native process differs')
  if t.verify_owner then assert(t.verify_owner(t.object,proof)==true,'Original entity closure owner retired')
  else assert(realm:same_world(t.object,proof),'Caller belongs to another real world')end
  local caller,fn=address(t.object),address(t.function_object)
  assert(t.function_object:type()=='UFunction'and t.function_object:GetFullName()==t.full_name,'Actual registered UFunction differs')
  -- Prove the target is an actual function of this live object's current class,
  -- not a file-supplied address or merely a cached name from another owner.
  local found=false;local class=assert(t.object:GetClass());local classes={}
  for _=1,64 do
   if not live(class)then break end
   local at=address(class);assert(not classes[at],'Class ancestry cycle');classes[at]=true
   class:ForEachFunction(function(f)
    if live(f)and address(f)==fn and f:GetFullName()==t.full_name then found=true;return true end
   end)
   if found then break end;class=class:GetSuperStruct()
  end
  assert(found,'UFunction not enumerated on actual caller class')
  local props,pointers,names={}, {}, {};local seen={}
  local path=assert(t.full_name:match('^%S+ (.+)$'),'Actual function full path required'):gsub(':','.')
  t.function_object:ForEachProperty(function(p)
   assert(#props<MAX,'Metadata property limit exceeded')
   local at=address(p);assert(not seen[at],'Duplicate actual property');seen[at]=true
   local name=p:GetFullName();local field_path=assert(name:match('^%S+ (.+)$')):gsub(':','.')
   assert(field_path:sub(1,#path+1)==path..'.','Property not owned by enumerated function')
   props[#props+1]=p;pointers[#pointers+1]=at;names[#names+1]=name
  end)
  assert(IsInGameThread()and realm:validate(proof,proof.pc),'Context changed before metadata getter call')
  assert(address(t.object)==caller and address(t.function_object)==fn,'Registered metadata handles changed')
  local created=assert(math.tointeger(tonumber(process.process_created_filetime)),'Exact native process creation time required')
  local pid=assert(math.tointeger(process.pid));local generation=assert(math.tointeger(proof.realm_generation))
  assert(pid>0 and created>0 and generation>0 and serial<0x7fffffffffffffff,'Actual lifecycle/serial bounds')
  serial=serial+1
  local bytes={string.pack('<c8I4I4I8I4I4I8I8I8I8I8','PALRFM01',1,0,serial,pid,#props,created,caller,fn,address(proof.world),generation)}
  for _,p in ipairs(pointers)do bytes[#bytes+1]=string.pack('<I8',p)end
  local request=root..'reflection-inspector-request.bin';local result=root..'reflection-inspector-result.json'
  -- The property userdata remain rooted in props through this synchronous C call.
  busy=true
  local ok,value=pcall(function()
   os.remove(result);write(request,table.concat(bytes));invoke()
   local metadata=J.decode(read(result));assert(metadata.kind=='reflection_metadata_only'and metadata.v==1 and metadata.target_called==false,'Unexpected inspector result')
   assert(metadata.request==hex(serial)and metadata.pid==pid and metadata.process_created_filetime==process.process_created_filetime
    and metadata.realm_generation==generation and metadata.caller==hex(caller)and metadata['function']==hex(fn)
    and metadata.world==hex(address(proof.world)),'Metadata reply lifecycle/identity differs')
   assert(IsInGameThread()and realm:validate(proof,proof.pc),'Context changed after metadata observation')
   assert(address(t.object)==caller and address(t.function_object)==fn and t.function_object:GetFullName()==t.full_name,'Metadata target retired')
   if t.verify_owner then assert(t.verify_owner(t.object,proof)==true,'Original entity metadata owner retired')
   else assert(realm:same_world(t.object,proof),'Metadata caller left the actual world')end
   if metadata.inspected then
    assert(metadata.property_count==#props and #metadata.properties==#props,'Metadata property enumeration incomplete')
    for i,p in ipairs(metadata.properties)do
     assert(p.index==i and p.address==hex(pointers[i])and address(props[i])==pointers[i],'Metadata property identity differs')
     p.full_name=names[i]
    end
   end
   metadata.function_full_name=t.full_name
   -- Observation only. Never feed this into game_ready, spawn, ACK or call gates.
   return metadata
  end)
  os.remove(request);busy=false
  if not ok then error(value,0)end
  return value
 end
 function api.stop()stopped=true;catalog={};os.remove(root..'reflection-inspector-request.bin')end
 return api
end
return M
