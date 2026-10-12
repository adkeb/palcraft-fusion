-- Pure expansion of the opt-in local proxy's row-local snapshot encoding.
-- No file/network/Unreal calls, identity generation, coverage, readiness or ACK.
local M={version=1,encoding='snapshot_palette_v1'}
local dir=assert(debug.getinfo(1,'S').source:match('^@(.*[/\\])'))
local Decoder={};Decoder.__index=Decoder
local RESERVED={encoding=true,mode=true,op_count=true,snapshot=true,palette=true,refs=true}
local MAX_OPS=8192 -- The existing World:ingest limit.
local function reject(reason)error('snapshot_transport:'..reason,0)end
local function integer(n)return type(n)=='number'and n==n and math.abs(n)<math.huge and n==math.floor(n)end
local function coordinate(at,n)
 if type(at)~='table'or #at~=n then return false end
 for i=1,n do if not integer(at[i])or math.abs(at[i])>30000000 then return false end end
 return true
end
local function inside(at,b)return at[1]>=b[1]and at[2]>=b[2]and at[3]>=b[3]and at[1]<b[4]and at[2]<b[5]and at[3]<b[6]end
local function same(a,b,n)
 if not coordinate(a,n)or not coordinate(b,n)then return false end
 for i=1,n do if a[i]~=b[i]then return false end end;return true
end
local function text(v)return type(v)=='string'and v~=''end
function M.new(options)
 local J=assert(options and options.json,'Existing JSON provider required')
 assert(J.array and J.null,'Existing JSON array/null provider required')
 return setmetatable({json=J,array_mt=getmetatable(J.array()),world=assert(options.world,'Existing World reducer required')},Decoder)
end
function Decoder:_array(value)return type(value)=='table'and getmetatable(value)==self.array_mt end
function Decoder:_clone(value,seen,checkpoint)
 if checkpoint then checkpoint()end
 if type(value)~='table'or value==self.json.null then return value end
 seen=seen or{};if seen[value]then reject('cycle')end;seen[value]=true
 local result={}
 for k,v in pairs(value)do result[k]=self:_clone(v,seen,checkpoint)end
 seen[value]=nil
 -- Preserve the SAME decoder's empty-array/object distinction and null identity.
 return setmetatable(result,getmetatable(value))
end
function Decoder:_fresh(row)
 local w=self.world
 return not(w.retired and w.retired[row.session])and not(w.session==row.session and row.seq<=w.seq)
end
function Decoder:_stage(row,id,at)
 local w=self.world;local stage=w.snapshots and w.snapshots[id]
 if not stage or w.session~=row.session or stage.dim~=row.dim then reject('snapshot_scope')end
 if not coordinate(stage.bounds,6)or not inside(at,stage.bounds)then reject('snapshot_bounds')end
 if (w.last_gap_seq or 0)>(stage.begin_seq or row.seq)then reject('snapshot_sequence_gap')end
 return stage
end
function Decoder:_body_scope(row,ops,checkpoint)
 if not self:_fresh(row)then return end -- Original duplicate/retired-row rules still decide.
 local id
 for _,op in ipairs(ops)do
  if checkpoint then checkpoint()end
  if type(op)~='table'or not text(op.snapshot)or not coordinate(op.at,3)then reject('snapshot_operation')end
  id=id or op.snapshot;if op.snapshot~=id then reject('mixed_snapshots')end
  self:_stage(row,id,op.at)
 end
end
function Decoder:_lifecycle_scope(row,lifecycle)
 if #lifecycle~=1 then reject('snapshot_lifecycle')end
 local event=lifecycle[1]
 if type(event)~='table'or not text(event.snapshot)or not coordinate(event.at,2)or not coordinate(event.bounds,6)
  or event.bounds[1]>=event.bounds[4]or event.bounds[2]>=event.bounds[5]or event.bounds[3]>=event.bounds[6]then reject('snapshot_lifecycle')end
 if event.op~='snapshot_begin'and event.op~='snapshot_end'and event.op~='snapshot_cancel'then reject('snapshot_lifecycle')end
 if not self:_fresh(row)or event.op=='snapshot_begin'then return end
 local w=self.world;local stage=w.snapshots and w.snapshots[event.snapshot]
 if not stage and event.op=='snapshot_cancel'then return end
 if not stage or w.session~=row.session or stage.dim~=row.dim or stage.player~=event.player
  or not same(stage.at,event.at,2)or not same(stage.bounds,event.bounds,6)then reject('snapshot_scope')end
 if event.op=='snapshot_end'and(w.last_gap_seq or 0)>(stage.begin_seq or row.seq)then reject('snapshot_sequence_gap')end
end
function Decoder:_resync_begin(row)
 -- A new complete BEGIN can start the real resync after a transport reconnect.
 -- World records the actual gap and retires every pre-gap partial first. A gap
 -- inside BODY/END still rejects; no missing row, dictionary value or ACK is made.
 if row.mode~='full'or row.op_count~=0 or not self:_array(row.ops)or #row.ops~=0
  or not self:_array(row.lifecycle)or #row.lifecycle~=1 then return false end
 self:_lifecycle_scope(row,row.lifecycle)
 local event=row.lifecycle[1]
 return event.op=='snapshot_begin'and not self.world.snapshots[event.snapshot]
end
function Decoder:expand(row,checkpoint)
 if type(row)=='table'and row.v==4 then
  self.dictionary=self.dictionary or dofile(dir..'snapshot_dictionary.lua').new(self)
  return self.dictionary:expand(row,checkpoint)
 end
 if type(row)~='table'or row.t~='blocks'or row.v~=3 or row.encoding~=M.encoding then reject('encoding')end
 if not text(row.session)or not text(row.dim)or not integer(row.seq)or row.seq<1
  or not integer(row.op_count)or row.op_count<0 or row.op_count>MAX_OPS then reject('envelope')end
 local w=self.world
 if self:_fresh(row)and w.session==row.session and w.seq>0 and row.seq>w.seq+1
  and not self:_resync_begin(row)then reject('sequence_gap')end
 local out={};for k,v in pairs(row)do if not RESERVED[k]then out[k]=self:_clone(v,nil,checkpoint)end end
 out.v=2
 if row.mode=='full'then
  if row.palette~=nil or row.refs~=nil or row.snapshot~=nil or not self:_array(row.ops)or #row.ops~=row.op_count then reject('full_row')end
  if row.op_count>0 then
   if row.lifecycle~=nil and(not self:_array(row.lifecycle)or #row.lifecycle~=0)then reject('mixed_body_lifecycle')end
   self:_body_scope(out,out.ops,checkpoint)
  else
   if not self:_array(row.lifecycle)then reject('snapshot_lifecycle')end
   self:_lifecycle_scope(out,out.lifecycle)
  end
 elseif row.mode=='palette'then
  if row.ops~=nil or not text(row.snapshot)or row.op_count<1 or not self:_array(row.palette)or not self:_array(row.refs)
   or #row.refs~=row.op_count or #row.palette<1 or #row.palette>row.op_count then reject('palette_row')end
  if row.lifecycle~=nil and(not self:_array(row.lifecycle)or #row.lifecycle~=0)then reject('mixed_body_lifecycle')end
  for _,template in ipairs(row.palette)do
   if checkpoint then checkpoint()end
   if type(template)~='table'or getmetatable(template)~=nil or template.at~=nil or template.snapshot~=nil then reject('template')end
  end
  out.ops=self.json.array();local referenced={}
  for _,ref in ipairs(row.refs)do
   if checkpoint then checkpoint()end
   if not self:_array(ref)or #ref~=4 or not integer(ref[1])or ref[1]<1 or ref[1]>#row.palette then reject('reference')end
   local at={ref[2],ref[3],ref[4]};if not coordinate(at,3)then reject('coordinate')end
   local op=self:_clone(row.palette[ref[1]],nil,checkpoint)
   referenced[ref[1]]=true
   op.at=self.json.array(at);op.snapshot=row.snapshot;out.ops[#out.ops+1]=op
  end
  for i=1,#row.palette do if not referenced[i]then reject('unused_template')end;if checkpoint then checkpoint()end end
  self:_body_scope(out,out.ops,checkpoint)
 else reject('mode')end
 -- The original World:ingest still validates the complete reconstructed op set
 -- before mutation. All downstream consumers receive this same complete v2 row.
 return out
end
function Decoder:reset()if self.dictionary then self.dictionary:reset()end end
return M
