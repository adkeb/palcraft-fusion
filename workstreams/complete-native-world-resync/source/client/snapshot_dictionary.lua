-- Snapshot-local FIELD dictionaries. Pure Lua data, no readiness/ACK/native call.
-- Definitions are complete decoded values; each published op gets its OWN copy.
local M={encoding='snapshot_field_dictionary_v1'}
local MAX_VALUES,MAX_SCOPE_WEIGHT,MAX_TOTAL_WEIGHT=4096,4*1024*1024,64*1024*1024
local function fail(reason)error('snapshot_transport:dictionary_'..reason,0)end
local function int(n)return type(n)=='number'and n==n and math.abs(n)<math.huge and n%1==0 end
local reserved={encoding=true,mode=true,op_count=true,snapshot=true,palette=true,refs=true,base=true,definitions=true,layouts=true}
function M.new(decoder)
 local state={decoder=decoder,scopes={},total=0,session=nil}
 local function weight(v,checkpoint,seen)
  if checkpoint then checkpoint()end
  if v==decoder.json.null or type(v)=='boolean'then return 1 end
  if type(v)=='number'then return 16 end
  if type(v)=='string'then return 32+#v end
  if type(v)~='table'then fail('value_type')end
  seen=seen or{};if seen[v]then fail('cycle')end;seen[v]=true
  local n=64;for k,x in pairs(v)do n=n+weight(k,checkpoint,seen)+weight(x,checkpoint,seen)end;seen[v]=nil;return n
 end
 local function drop(id)
  local old=state.scopes[id];if old then state.total=state.total-old.weight;state.scopes[id]=nil end
 end
 function state:reset()self.scopes={};self.total=0;self.session=nil end
 function state:prune()
  local world=decoder.world
  for id,s in pairs(self.scopes)do
   if world.session~=s.session or world.snapshots[id]~=s.stage or s.stage.dim~=s.dim then drop(id)end
  end
 end
 local function header(row,checkpoint)
  local out={};for k,v in pairs(row)do if not reserved[k]then out[k]=decoder:_clone(v,nil,checkpoint)end end;out.v=2;return out
 end
 function state:expand(row,checkpoint)
  if row.v~=4 or row.encoding~=M.encoding then fail('encoding')end
  if type(row.session)~='string'or row.session==''or type(row.dim)~='string'or not int(row.seq)or row.seq<1
   or not int(row.op_count)or row.op_count<0 or row.op_count>8192 then fail('envelope')end
  local w=decoder.world
   if decoder:_fresh(row)and w.session==row.session and w.seq>0 and row.seq>w.seq+1
    and not decoder:_resync_begin(row)then fail('sequence_gap')end
  local out=header(row,checkpoint)
  -- Match World:ingest's existing envelope-before-batch duplicate/retired gates.
  -- Ignored rows neither change dictionaries nor publish body/lifecycle/ACK.
  if not decoder:_fresh(row)then out.ops=decoder.json.array();out.lifecycle=nil;return out,nil end
  self:prune()
  local transaction
  if row.mode=='full'then
   if row.base~=nil or row.definitions~=nil or row.layouts~=nil or row.palette~=nil or row.refs~=nil or row.snapshot~=nil
    or not decoder:_array(row.ops)or#row.ops~=row.op_count then fail('full_row')end
   if row.op_count>0 then
    if row.lifecycle~=nil and(not decoder:_array(row.lifecycle)or#row.lifecycle~=0)then fail('mixed_body_lifecycle')end
    decoder:_body_scope(out,out.ops,checkpoint)
   else
    if not decoder:_array(row.lifecycle)then fail('lifecycle')end
    decoder:_lifecycle_scope(out,out.lifecycle)
    local event=out.lifecycle[1]
    if event.op=='snapshot_begin'then
     transaction=function()
      local stage=w.snapshots[event.snapshot]
      if not stage or w.session~=out.session or stage.dim~=out.dim or stage.begin_seq~=out.seq then fail('accepted_begin')end
      drop(event.snapshot)
      state.scopes[event.snapshot]={stage=stage,session=out.session,dim=out.dim,values={},count=0,weight=0}
      state.session=out.session
     end
    else transaction=function()drop(event.snapshot)end end
   end
  elseif row.mode=='fields'then
   if row.ops~=nil or row.palette~=nil or type(row.snapshot)~='string'or row.snapshot==''or row.op_count<1
    or not int(row.base)or row.base<0 or not decoder:_array(row.definitions)or not decoder:_array(row.layouts)
    or not decoder:_array(row.refs)or#row.refs~=row.op_count or#row.layouts<1 or#row.layouts>row.op_count
    or(row.lifecycle~=nil and(not decoder:_array(row.lifecycle)or#row.lifecycle~=0))then fail('fields_row')end
   local s=self.scopes[row.snapshot];local stage=w.snapshots[row.snapshot]
   if not s or s.stage~=stage or s.session~=row.session or s.dim~=row.dim or stage.ending or row.base~=s.count then fail('scope_base')end
   if s.count+#row.definitions>MAX_VALUES then fail('definition_count')end
   local definitions,added={},0
   for i,v in ipairs(row.definitions)do
    added=added+weight(v,checkpoint)
    if s.weight+added>MAX_SCOPE_WEIGHT or self.total+added>MAX_TOTAL_WEIGHT then fail('definition_weight')end
    definitions[i]=decoder:_clone(v,nil,checkpoint)
   end
   for _,layout in ipairs(row.layouts)do
    if not decoder:_array(layout)or#layout<1 then fail('layout')end
    local seen={}
    for _,name in ipairs(layout)do
     if type(name)~='string'or name=='at'or name=='snapshot'or seen[name]then fail('layout_key')end
     seen[name]=true;if checkpoint then checkpoint()end
    end
   end
   out.ops=decoder.json.array();local used_new,used_layout={},{}
   for _,ref in ipairs(row.refs)do
    if checkpoint then checkpoint()end
    if not decoder:_array(ref)or not int(ref[1])or ref[1]<1 or ref[1]>#row.layouts then fail('reference')end
    local layout=row.layouts[ref[1]]
    if #ref~=4+#layout then fail('reference_fields')end
    local at=decoder.json.array({ref[2],ref[3],ref[4]});decoder:_stage(row,row.snapshot,at)
    local op={at=at,snapshot=row.snapshot};used_layout[ref[1]]=true
    for i,name in ipairs(layout)do
     local cell=ref[4+i]
     if not decoder:_array(cell)or#cell~=2 or(cell[1]~=0 and cell[1]~=1)then fail('cell')end
     local v=cell[2]
     if cell[1]==1 then
      if not int(v)or v<1 or v>s.count+#definitions then fail('cell_id')end
      if v>s.count then used_new[v-s.count]=true;v=definitions[v-s.count]else v=s.values[v]end
     end
     op[name]=decoder:_clone(v,nil,checkpoint)
    end
    out.ops[#out.ops+1]=op
   end
   for i=1,#definitions do if not used_new[i]then fail('unused_definition')end end
   for i=1,#row.layouts do if not used_layout[i]then fail('unused_layout')end end
   decoder:_body_scope(out,out.ops,checkpoint)
   transaction=function()
    if state.scopes[row.snapshot]~=s or w.snapshots[row.snapshot]~=stage or w.session~=out.session or w.seq~=out.seq then fail('accepted_body')end
    for i,v in ipairs(definitions)do s.values[s.count+i]=v end
    s.count=s.count+#definitions;s.weight=s.weight+added;state.total=state.total+added
   end
  else fail('mode')end
  -- The closure changes only private decoder state after the FULL original row
  -- passes World:ingest. It cannot publish geometry, coverage or native commit.
  return out,transaction
 end
 return state
end
return M
