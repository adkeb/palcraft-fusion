-- Optional owned Lua -> UFunction diagnostics. No forced GC or argument logging.
local M={}
function M.new(o)
 if os.getenv('PALCRAFT_LUA_SDK_TRACE')~='calls'then return nil end
 local registry=debug.getregistry()
 local key='__PalCraftOwnedSDKCallTrace'
 if registry[key]then return registry[key]end
 local prefixes={}
 for _,p in ipairs(assert(o.owned_dirs))do
  prefixes[#prefixes+1]=p:gsub('\\','/'):lower():gsub('/+$','')..'/'
 end
 local api={installed=false};local seq=0
 local function owned(source)
  if type(source)~='string'or source:sub(1,1)~='@'then return false end
  local path=source:sub(2):gsub('\\','/'):lower()
  for _,p in ipairs(prefixes)do if path:sub(1,#p)==p then return true end end
  return false
 end
 local function heap()
  local ok,n=pcall(collectgarbage,'count')
  return ok and type(n)=='number'and n or nil
 end
 local function number(n)return n and string.format('%.3f',n)or'unavailable'end
 local function emit(phase,id,name,source,line,n,before)
  print(('[PalCraft SDK] %s seq=%d function=%q source=%q line=%d heap_kib=%s delta_kib=%s\n')
   :format(phase,id,name,source,line or-1,number(n),number(n and before and n-before)))
 end
 local function returned(id,name,source,line,before,...)
  pcall(emit,'return',id,name,source,line,heap(),before)
  return ... -- Preserve zero/multiple returns and nil positions without a result table.
 end
 function api.tick()
  if api.installed then return true end
  -- SDK UFunction::construct lazily registers this exact luaL metatable.
  local mt=rawget(registry,'UFunction')
  if type(mt)~='table'or type(rawget(mt,'__call'))~='function'then return false end
  local original=mt.__call
  mt.__call=function(fn,...)
   local site=debug.getinfo(2,'Sl')
   local accepted=site and owned(site.source)
   if site and site.source=='PalCraft operation'and api.operation_dispatcher then
    -- The real file-queue dispatcher remains on stack while its existing pcall runs.
    local level=3
    while not accepted do
     local parent=debug.getinfo(level,'f');if not parent then break end
     accepted=parent.func==api.operation_dispatcher;level=level+1
    end
   end
   if not accepted then return original(fn,...)end
   seq=seq+1;local id=seq
   local ok,name=pcall(function()return fn:GetFullName()end)
   if not ok or type(name)~='string'then name='<metadata-unavailable>'end
   local before=heap()
   pcall(emit,'enter',id,name,site.source,site.currentline,before)
   -- The original call is evaluated once, directly; its errors propagate unchanged.
   return returned(id,name,site.source,site.currentline,before,original(fn,...))
  end
  api.installed=true
  pcall(print,'[PalCraft SDK] trace installed metatable=UFunction scope=owned-Scripts heap=count-only\n')
  return true
 end
 registry[key]=api
 api.tick() -- If absent, only the existing normal callback tries again.
 return api
end
return M
