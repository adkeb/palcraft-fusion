-- Complete latest visual poses use the existing capture tick and original
-- capture verifier. World rows/sequence/offset/END/ACK never enter this module.
local M={};local keys={'mc_uuid','world_session','dim','view','mapping','mc_epoch','pal_uid','session_id','generation'}
local host_keys={'v','world_id','pal_uid','mc_uuid','mc_name','server_session_id','session_id','generation','expires_at','legacy'}
local function same(a,b)
 if not a or not b then return false end
 for _,key in ipairs(keys)do if a[key]~=b[key]then return false end end;return true
end
local function same_host(a,b)
 if not a or not b then return false end
 for _,key in ipairs(host_keys)do if a[key]~=b[key]then return false end end;return true
end
local function read(path,limit)
 local f=io.open(path,'rb');if not f then return end
 local bytes=f:read(limit+1);f:close();assert(bytes and#bytes<=limit,'Capture mailbox bytes exceed bound');return bytes
end
function M.new(o)
 local J,root=assert(o.json),assert(o.root);local current,receive=assert(o.current),assert(o.receive)
 local current_host=assert(o.current_host)
 local job,last;local api={}
 local function index()
  local bytes=read(root..'entity-capture-stream/index.json',32768);if not bytes then return end
  local i=J.decode(bytes);assert(i.schema==1 and type(i.records)=='table'and#i.records<=16,'Original bounded capture index required')
  local fence,host=current(),current_host()
  if i.stale or not fence or not host or i.host_session_id~=host.session_id or i.generation~=host.generation then return end
  for _,entry in ipairs(i.records)do if same(entry,fence)then
   assert(type(entry.serial)=='number'and math.tointeger(entry.serial)and entry.serial>0,'Actual capture serial required')
   assert(type(entry.payload)=='string'and entry.payload:match('^entity%-capture%-stream/%x+%.json$')
    and#entry.payload==#'entity-capture-stream/'+64+#'.json','Owned fixed capture payload path required')
   assert(type(entry.bytes)=='number'and entry.bytes>0 and entry.bytes<=8*1024*1024,'Complete capture byte bound required')
   return entry,host
  end end
 end
 function api.tick(budget_ms)
  local fence,host=current(),current_host()
  if job and(not same(job.entry,fence)or not same_host(job.host,host))then job=nil end
  if not job then
   local entry,accepted_host=index();if not entry then return end
   local mark=entry.payload..':'..entry.producer..':'..entry.epoch..':'..entry.seq..':'..accepted_host.session_id..':'..accepted_host.generation
   if mark==last then return end
   local bytes=read(root..entry.payload,8*1024*1024);if not bytes then return end
   local task={entry=entry,mark=mark,host={}}
   for _,key in ipairs(host_keys)do task.host[key]=accepted_host[key]end
   task.co=coroutine.create(function()
    return J.decode_cooperative(bytes,{max_bytes=8*1024*1024},function()
     if os.clock()>=task.deadline then coroutine.yield()end
    end)
   end)
   job=task
  end
  job.deadline=os.clock()+(budget_ms or 2)/1000
  local ok,value=coroutine.resume(job.co)
  if not ok then job=nil;error(value,0)end
  if coroutine.status(job.co)~='dead'then return end
  local completed=job;job=nil
  local e=completed.entry
  -- Atomic payload/index may advance between file reads. Require the actual
  -- complete payload to match the chosen index; retry only pure data on a race.
  if value.t~='entity_visual_cache'or value.complete~=true or not same(value,e)
   or value.producer~=e.producer or value.epoch~=e.epoch or value.seq~=e.seq then return end
  if not same(value,current())or not same_host(completed.host,current_host())or not same_host(value.host_session,completed.host)then return end
  last=completed.mark
  -- Original receive/host/age/Actor/texture checks and all Unreal callbacks run
  -- here on the real caller stack, never on the JSON preparation coroutine.
  return receive(value)
 end
 function api.stop()job=nil;last=nil end
 return api
end
return M
