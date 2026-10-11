-- Complete latest visual poses use the existing capture tick and original
-- capture verifier. World rows/sequence/offset/END/ACK never enter this module.
local M={};local keys={'mc_uuid','world_session','dim','view','mapping','mc_epoch','pal_uid','session_id','generation'}
local function same(a,b)
 if not a or not b then return false end
 for _,key in ipairs(keys)do if a[key]~=b[key]then return false end end;return true
end
local function read(path,limit)
 local f=io.open(path,'rb');if not f then return end
 local bytes=f:read(limit+1);f:close();assert(bytes and#bytes<=limit,'Capture mailbox bytes exceed bound');return bytes
end
function M.new(o)
 local J,root=assert(o.json),assert(o.root);local current,receive=assert(o.current),assert(o.receive)
 local job,last;local api={}
 local function index()
  local bytes=read(root..'entity-capture-stream/index.json',32768);if not bytes then return end
  local i=J.decode(bytes);assert(i.schema==1 and type(i.records)=='table'and#i.records<=16,'Original bounded capture index required')
  local fence=current();if i.stale or not fence or i.host_session_id~=fence.session_id or i.generation~=fence.generation then return end
  for _,entry in ipairs(i.records)do if same(entry,fence)then
   assert(type(entry.serial)=='number'and math.tointeger(entry.serial)and entry.serial>0,'Actual capture serial required')
   assert(type(entry.payload)=='string'and entry.payload:match('^entity%-capture%-stream/%x+%.json$')
    and#entry.payload==#'entity-capture-stream/'+64+#'.json','Owned fixed capture payload path required')
   assert(type(entry.bytes)=='number'and entry.bytes>0 and entry.bytes<=8*1024*1024,'Complete capture byte bound required')
   return entry
  end end
 end
 function api.tick(budget_ms)
  local fence=current()
  if job and not same(job.entry,fence)then job=nil end
  if not job then
   local entry=index();if not entry then return end
   local mark=entry.payload..':'..entry.producer..':'..entry.epoch..':'..entry.seq
   if mark==last then return end
   local bytes=read(root..entry.payload,8*1024*1024);if not bytes then return end
   local task={entry=entry,mark=mark}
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
  if not same(value,current())then return end
  last=completed.mark
  -- Original receive/host/age/Actor/texture checks and all Unreal callbacks run
  -- here on the real caller stack, never on the JSON preparation coroutine.
  return receive(value)
 end
 function api.stop()job=nil;last=nil end
 return api
end
return M
