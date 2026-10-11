-- One real consumer composition; the companion keeps its sole reducer/journal/timer.
local M={version=2}
function M.new(o)
 assert(o and o.client_dir and o.companion and(o.initial_view or o.owner_only==true),
  'Real companion and initial view or explicit cold owner initialization required')
 local dir=o.client_dir:gsub('\\','/'):gsub('/?$','/')
 return dofile(dir..'companion_chunk_bridge.lua').compose(o)
end
return M
