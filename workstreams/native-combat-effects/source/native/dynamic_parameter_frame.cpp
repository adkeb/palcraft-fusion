// SOURCE ONLY. Independent opaque frame/value engine; no old Lua marshaller.
// Calls are dormant until a future approved owner explicitly calls action Call.
#include "ue4ss_exports.hpp"
#include "windows_paths.hpp"
#include <cstdio>
#include <cstdlib>
#include <cstdarg>
#include <cmath>
#include <limits>
#include <algorithm>
#include <string>

namespace palcraft_dynamic {
constexpr uint32_t MaxNodes=512,MaxFrames=16,MaxValues=32,MaxPayload=4096;
enum Action:uint32_t {Begin=1,Create=2,Set=3,Call=4,Take=5,Copy=6,Read=7,DropValue=8,DropFrame=9,Finish=10,CheckCopy=11};
enum Kind:uint32_t {Opaque=0,Bool=1,Signed=2,Unsigned=3,Real=4,Object=5,Name=6,String=7,Struct=8,Enum=9};
enum Role:uint32_t {Child=0,Input=1,Output=2,Return=3};
// No ProcessEvent code pointer crosses the wire. Only Create supplies actual
// opaque UObject/UFunction metadata handles; Call uses an owned frame token.
struct Wire {
 char magic[8];uint32_t version,action;uint64_t request;uint32_t pid,count;
 uint64_t created,world,generation,scope,frame,value,caller,function;
 uint32_t target,node,kind,payload_size;
};
struct NodeWire {uint64_t property;uint32_t parent,kind,role,reserved;};
static_assert(sizeof(Wire)==112&&offsetof(Wire,caller)==80&&sizeof(NodeWire)==24);
using Init=void(__fastcall*)(const void*,void*);
using Destroy=void(__fastcall*)(const void*,void*);
using CompleteCopy=void(__fastcall*)(const void*,void*,const void*);
using SameType=bool(__fastcall*)(const void*,const void*);
using SetSigned=void(__fastcall*)(const void*,void*,int64_t);
using SetUnsigned=void(__fastcall*)(const void*,void*,uint64_t);
using SetReal=void(__fastcall*)(void*,void*,double);
using SetBool=void(__fastcall*)(void*,void*,bool);
using GetBool=bool(__fastcall*)(void*,const void*);
using GetSigned=int64_t(__fastcall*)(void*,void*);
using GetUnsigned=uint64_t(__fastcall*)(void*,const void*);
using GetReal=double(__fastcall*)(void*,const void*);
using SetObject=void(__fastcall*)(const void*,void*,void*);
using GetObject=void*(__fastcall*)(const void*,const void*);
using Underlying=void*(__fastcall*)(void*);
using Import=const wchar_t*(__fastcall*)(const void*,const wchar_t*,void*,int32_t,void*,void*);
// The exact SDK0bb MSVC export writes its FNameEntryId into RDX's hidden
// return storage, then returns that same pointer; it does not return EAX alone.
using NameIndex=void*(__fastcall*)(const void*,uint32_t*);
using NameNumber=int32_t(__fastcall*)(const void*);
using ProcessEvent=void(__fastcall*)(void*,void*,void*);
struct Exports {
 Getters g{};Init initialize{};Destroy destroy{};CompleteCopy copy{};SameType same{};
 SetSigned set_signed{};SetUnsigned set_unsigned{};SetReal set_real{};SetBool set_bool{};
 GetBool get_bool{};GetSigned get_signed{};GetUnsigned get_unsigned{};GetReal get_real{};
 SetObject set_object{};GetObject get_object{};Underlying underlying{};Import import{};ProcessEvent process_event{};
 NameIndex name_index{};NameNumber name_number{};
};
bool resolve_all(HMODULE m,Exports&e){
 return resolve_getters(m,e.g)&&
 resolve(m,"?InitializeValue@FProperty@Unreal@RC@@QEBAXPEAX@Z",e.initialize)&&
 resolve(m,"?DestroyValue@FProperty@Unreal@RC@@QEBAXPEAX@Z",e.destroy)&&
 resolve(m,"?CopyCompleteValue@FProperty@Unreal@RC@@QEBAXPEAXPEBX@Z",e.copy)&&
 resolve(m,"?SameType@FProperty@Unreal@RC@@QEBA_NPEBV123@@Z",e.same)&&
 resolve(m,"?SetIntPropertyValue@FNumericProperty@Unreal@RC@@QEBAXPEAX_J@Z",e.set_signed)&&
 resolve(m,"?SetIntPropertyValue@FNumericProperty@Unreal@RC@@QEBAXPEAX_K@Z",e.set_unsigned)&&
 resolve(m,"?SetFloatingPointPropertyValue@FNumericProperty@Unreal@RC@@QEAAXPEAXN@Z",e.set_real)&&
 resolve(m,"?SetPropertyValue@FBoolProperty@Unreal@RC@@QEAAXPEAX_N@Z",e.set_bool)&&
 resolve(m,"?GetPropertyValue@FBoolProperty@Unreal@RC@@QEAA_NPEBX@Z",e.get_bool)&&
 resolve(m,"?GetSignedIntPropertyValue@FNumericProperty@Unreal@RC@@QEAA_JPEAX@Z",e.get_signed)&&
 resolve(m,"?GetUnsignedIntPropertyValue@FNumericProperty@Unreal@RC@@QEAA_KPEBX@Z",e.get_unsigned)&&
 resolve(m,"?GetFloatingPointPropertyValue@FNumericProperty@Unreal@RC@@QEAANPEBX@Z",e.get_real)&&
 resolve(m,"?SetObjectPropertyValue@FObjectPropertyBase@Unreal@RC@@QEBAXPEAXPEAVUObject@23@@Z",e.set_object)&&
 resolve(m,"?GetObjectPropertyValue@FObjectPropertyBase@Unreal@RC@@QEBAPEAVUObject@23@PEBX@Z",e.get_object)&&
 resolve(m,"?GetUnderlyingProperty@FEnumProperty@Unreal@RC@@QEAAPEAVFNumericProperty@23@XZ",e.underlying)&&
 resolve(m,"?ImportText@FProperty@Unreal@RC@@QEBAPEB_WPEB_WPEAXHPEAVUObject@23@PEAVFOutputDevice@23@@Z",e.import)&&
 resolve(m,"?ProcessEvent@UObject@Unreal@RC@@QEAAXPEAVUFunction@23@PEAX@Z",e.process_event)&&
 resolve(m,"?GetComparisonIndex@FName@Unreal@RC@@QEBA?AUFNameEntryId@23@XZ",e.name_index)&&
 resolve(m,"?GetNumber@FName@Unreal@RC@@QEBAHXZ",e.name_number);
}
struct Storage {
 void*base{};uint8_t*data{};uint32_t bytes{},alignment{};
 bool allocate(uint32_t size,uint32_t align){
  if(base||!power2(int32_t(align))||size>65535)return false;
  size=std::max(size,1u);size_t required=size_t(size)+align-1;
  base=VirtualAlloc(nullptr,required,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE);if(!base)return false;
  data=reinterpret_cast<uint8_t*>((reinterpret_cast<uintptr_t>(base)+align-1)&~uintptr_t(align-1));
  bytes=size;alignment=align;return true;
 }
 void free(){if(base)VirtualFree(base,0,MEM_RELEASE);base=nullptr;data=nullptr;bytes=alignment=0;}
};
struct Node {NodeWire wire{};int32_t offset{},size{},alignment{},array_dim{},element_size{};uint64_t flags{};uint32_t absolute{},top{};bool written{};};
struct Frame {
 uint64_t id{},caller{},function{};uint32_t target{},count{},top_count{},initialized{},refs{};
 uint16_t parms{},return_offset{};int16_t function_alignment{};uint8_t num{};bool called{};Storage memory{};Node nodes[MaxNodes]{};
};
struct Value {uint64_t id{};Frame*source{};uint32_t node{};Storage memory{};};
struct Scope {
 uint64_t id{},created{},world{},generation{};uint32_t pid{},thread{};HMODULE module{};Exports exports{};
 Frame frames[MaxFrames]{};Value values[MaxValues]{};
};
Scope scope{};LONG busy=0;
HMODULE bound_module{};Exports bound_exports{};uint32_t bound_pid{};uint64_t bound_created{};
struct Result {bool ok{},target_called{};const char*stage="request";uint64_t scope{},frame{},value{};uint32_t parms{},alignment{},count{};Kind kind=Opaque;int64_t signed_value{};uint64_t unsigned_value{};double real_value{};bool bool_value{},name_observed{};uint32_t name_comparison_index{};int32_t name_number{};};
uint64_t token(){HCRYPTPROV p=0;uint64_t n=0;if(CryptAcquireContextW(&p,nullptr,nullptr,PROV_RSA_AES,CRYPT_VERIFYCONTEXT)){if(!CryptGenRandom(p,sizeof n,reinterpret_cast<BYTE*>(&n)))n=0;CryptReleaseContext(p,0);}return n;}
Frame*frame(uint64_t id){if(!id)return nullptr;for(auto&f:scope.frames)if(f.id==id)return&f;return nullptr;}
Value*value(uint64_t id){if(!id)return nullptr;for(auto&v:scope.values)if(v.id==id)return&v;return nullptr;}
bool current_scope(const Wire&w){return scope.id&&w.scope==scope.id&&w.pid==scope.pid&&w.created==scope.created&&w.world==scope.world&&w.generation==scope.generation&&scope.thread==GetCurrentThreadId()&&GetModuleHandleW(L"UE4SS.dll")==scope.module&&current_process(w.pid,w.created);}
bool metadata_alive(const Frame&f){for(uint32_t i=0;i<f.count;i++)if(!pointer(f.nodes[i].wire.property))return false;return true;}
bool unchanged_layout(const Frame&f){
 auto&e=scope.exports;const void*fn=reinterpret_cast<void*>(f.function);uint16_t parms=0,ret=0;uint8_t num=0;int16_t alignment=0;
 if(!copy_reference(e.g.parms(fn),parms)||!copy_reference(e.g.ret(fn),ret)||!copy_reference(e.g.num(fn),num)||!copy_reference(e.g.function_alignment(fn),alignment)||parms!=f.parms||ret!=f.return_offset||num!=f.num||alignment!=f.function_alignment)return false;
 for(uint32_t i=0;i<f.count;i++){const auto&n=f.nodes[i];const void*p=reinterpret_cast<void*>(n.wire.property);int32_t offset=0,dim=0,element=0;uint64_t flags=0;
  if(!copy_reference(e.g.offset(p),offset)||!copy_reference(e.g.array_dim(p),dim)||!copy_reference(e.g.element_size(p),element)||!copy_reference(e.g.flags(p),flags)||offset!=n.offset||dim!=n.array_dim||element!=n.element_size||flags!=n.flags||e.g.size(p)!=n.size||e.g.alignment(p)!=n.alignment)return false;
 }return true;
}
void destroy_value(Value&v){if(!v.id)return;scope.exports.destroy(reinterpret_cast<void*>(v.source->nodes[v.node-1].wire.property),v.memory.data);v.memory.free();--v.source->refs;v={};}
void destroy_frame(Frame&f){
 if(!f.id)return;for(uint32_t remaining=f.initialized;remaining;--remaining){uint32_t n=0;for(uint32_t i=0;i<f.count;i++)if(!f.nodes[i].wire.parent&&++n==remaining){scope.exports.destroy(reinterpret_cast<void*>(f.nodes[i].wire.property),f.memory.data+f.nodes[i].absolute);break;}}
 f.memory.free();f={};
}
bool descendant(const Frame&f,uint32_t n,uint32_t root){for(uint32_t steps=0;steps<f.count&&n;steps++){if(n==root)return true;n=f.nodes[n-1].wire.parent;}return false;}
bool create(const Wire&w,const NodeWire*input,Result&r){
 if(w.target<1||w.target>5||!pointer(w.caller)||!pointer(w.function)||!w.count||w.count>MaxNodes){r.stage="fixed_catalog_target";return false;}
 Frame*dst=nullptr;for(auto&f:scope.frames)if(!f.id){dst=&f;break;}if(!dst){r.stage="frame_capacity";return false;}
 auto&e=scope.exports;Frame local{};local.caller=w.caller;local.function=w.function;local.target=w.target;local.count=w.count;
 const void*fn=reinterpret_cast<void*>(w.function);int16_t function_alignment=0;
 if(!copy_reference(e.g.parms(fn),local.parms)||!copy_reference(e.g.ret(fn),local.return_offset)||!copy_reference(e.g.num(fn),local.num)||!copy_reference(e.g.function_alignment(fn),function_alignment)){r.stage="function_metadata";return false;}
 if(function_alignment<0||(function_alignment&&!power2(function_alignment))){r.stage="function_alignment";return false;}
 local.function_alignment=function_alignment;
 uint32_t alignment=std::max<int32_t>(function_alignment,1);uint32_t returns=0;
 for(uint32_t i=0;i<w.count;i++){
  auto&n=local.nodes[i];n.wire=input[i];const void*p=reinterpret_cast<void*>(n.wire.property);
  if(!pointer(n.wire.property)||n.wire.reserved||n.wire.parent>i||n.wire.kind>Enum){r.stage="property_metadata_pointer";return false;}
  if(!copy_reference(e.g.offset(p),n.offset)||!copy_reference(e.g.flags(p),n.flags)||!copy_reference(e.g.array_dim(p),n.array_dim)||!copy_reference(e.g.element_size(p),n.element_size)){r.stage="property_metadata_reference";return false;}
  n.size=e.g.size(p);n.alignment=e.g.alignment(p);uint32_t span=local.parms,base=0;
  if(n.wire.parent){const auto&parent=local.nodes[n.wire.parent-1];if(parent.wire.kind!=Struct||n.wire.role!=Child){r.stage="actual_struct_parent";return false;}span=uint32_t(parent.element_size);base=parent.absolute;n.top=parent.top;}
  else {n.top=i;if(n.wire.role<Input||n.wire.role>Return){r.stage="owner_parameter_role";return false;}++local.top_count;alignment=std::max(alignment,uint32_t(std::max(n.alignment,0)));}
  if(n.offset<0||n.size<=0||n.array_dim<=0||n.element_size<=0||uint64_t(n.element_size)*uint32_t(n.array_dim)!=uint32_t(n.size)||!power2(n.alignment)||uint32_t(n.offset)>span||uint32_t(n.size)>span-uint32_t(n.offset)||n.offset%n.alignment){r.stage="property_span";return false;}
  n.absolute=base+uint32_t(n.offset);if(n.absolute%uint32_t(n.alignment)){r.stage="absolute_property_alignment";return false;}
  alignment=std::max(alignment,uint32_t(n.alignment));
  if(n.wire.role==Return){if(local.return_offset==0xffff||n.absolute!=local.return_offset){r.stage="actual_return_offset";return false;}++returns;}
  else if(!n.wire.parent&&local.return_offset!=0xffff&&n.absolute==local.return_offset){r.stage="return_role_required";return false;}
  for(uint32_t j=0;j<i;j++)if(n.wire.parent==local.nodes[j].wire.parent&&n.wire.property==local.nodes[j].wire.property){r.stage="duplicate_property";return false;}
 }
 if(local.top_count!=local.num||returns!=(local.return_offset==0xffff?0u:1u)){r.stage="complete_function_parameters";return false;}
 local.id=token();if(!local.id||frame(local.id)||value(local.id)||!local.memory.allocate(local.parms,alignment)){r.stage="frame_allocation";return false;}
 // Initialize ONLY complete top-level values. Struct initialization recursively
 // owns its children; separately initializing them would double-own non-PODs.
 for(uint32_t i=0;i<local.count;i++)if(!local.nodes[i].wire.parent){e.initialize(reinterpret_cast<void*>(local.nodes[i].wire.property),local.memory.data+local.nodes[i].absolute);++local.initialized;}
 *dst=local;r.frame=dst->id;r.parms=dst->parms;r.alignment=dst->memory.alignment;r.count=dst->top_count;r.stage="actual_dynamic_frame_initialized";return true;
}
bool signed_fits(int64_t n,uint32_t bytes){if(bytes==8)return true;if(bytes!=1&&bytes!=2&&bytes!=4)return false;auto bits=bytes*8;return n>=-(int64_t(1)<<(bits-1))&&n<=(int64_t(1)<<(bits-1))-1;}
bool unsigned_fits(uint64_t n,uint32_t bytes){return bytes==8||((bytes==1||bytes==2||bytes==4)&&n<=(uint64_t(1)<<(bytes*8))-1);}
bool set_primitive(Frame&f,Node&n,void*data,const Wire&w,const uint8_t*payload,Result&r){
 auto&e=scope.exports;void*p=reinterpret_cast<void*>(n.wire.property);if(n.array_dim!=1){r.stage="scalar_array_dimension";return false;}
 auto kind=Kind(n.wire.kind);uint64_t u=0;int64_t s=0;double d=0;
 if(w.payload_size==8){std::memcpy(&u,payload,8);std::memcpy(&s,payload,8);std::memcpy(&d,payload,8);}
 switch(kind){
 case Bool:if(w.kind!=Bool||w.payload_size!=1||payload[0]>1)return false;e.set_bool(p,data,payload[0]!=0);break;
 case Signed:if(w.kind!=Signed||w.payload_size!=8||!signed_fits(s,n.size))return false;e.set_signed(p,data,s);break;
 case Unsigned:if(w.kind!=Unsigned||w.payload_size!=8||!unsigned_fits(u,n.size))return false;e.set_unsigned(p,data,u);break;
 case Enum:{if(w.kind!=Signed||w.payload_size!=8)return false;void*under=e.underlying(p);if(!pointer(reinterpret_cast<uintptr_t>(under)))return false;int32_t bytes=e.g.size(under);if(s<0||!unsigned_fits(uint64_t(s),bytes))return false;e.set_unsigned(under,data,uint64_t(s));break;}
 case Real:if(w.kind!=Real||w.payload_size!=8||!std::isfinite(d)||(n.size!=4&&n.size!=8)||(n.size==4&&std::abs(d)>std::numeric_limits<float>::max()))return false;e.set_real(p,data,d);break;
 case Object:if(w.kind!=Object||w.payload_size!=8||n.size!=8||(u&&!pointer(u)))return false;e.set_object(p,data,reinterpret_cast<void*>(u));break;
 case Name:case String:{
  if(w.kind!=kind||w.payload_size>2048||std::memchr(payload,0,w.payload_size))return false;
  std::wstring text;
  if(w.payload_size){
   int chars=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,reinterpret_cast<const char*>(payload),w.payload_size,nullptr,0);if(chars<=0)return false;
   text.resize(chars);if(MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,reinterpret_cast<const char*>(payload),w.payload_size,text.data(),chars)!=chars)return false;
  }
  for(wchar_t c:text)if(c<L' ')return false;
  // Flags0 is a literal import. Adding quotes/escapes changes the requested
  // Name/String; the old consumed-end check cannot prove the imported value.
  const wchar_t*end=e.import(p,text.c_str(),data,0,reinterpret_cast<void*>(f.caller),nullptr);if(end!=text.c_str()+text.size())return false;
  if(kind==Name){
   if(n.size!=8||e.name_index(data,&r.name_comparison_index)!=&r.name_comparison_index)return false;
   r.name_number=e.name_number(data);r.name_observed=true;
  }
  break;
 }
 case Opaque:case Struct:return w.kind==Opaque&&w.payload_size==0; // Explicit initialized default/nil.
 default:return false;
 }
 return true;
}
Result perform(const Wire&w,const NodeWire*nodes,const uint8_t*payload){
 Result r{};r.scope=scope.id;r.frame=w.frame;r.value=w.value;
 const bool cleanup=w.action==Finish||w.action==DropValue||w.action==DropFrame;
 if(!current_process(w.pid,w.created)||!w.request||!w.generation||(!cleanup&&!pointer(w.world))){r.stage="process_realm";return r;}
 if(w.action==Begin){
  if(scope.id||w.scope||w.frame||w.value||w.caller||w.function||w.count||w.payload_size){r.stage="scope_already_owned";return r;}
  HMODULE m=GetModuleHandleW(L"UE4SS.dll");
  // One exact fingerprint per live module/process binding, not a 20MB file hash
  // for every NPC. Module liveness and process epoch are checked per command.
  if(!m){r.stage="exact_module_exports";return r;}
  if(m!=bound_module||w.pid!=bound_pid||w.created!=bound_created){Exports e{};if(!fingerprint(m)||!resolve_all(m,e)){r.stage="exact_module_exports";return r;}bound_module=m;bound_exports=e;bound_pid=w.pid;bound_created=w.created;}
  auto id=token();if(!id){r.stage="scope_token";return r;}scope.id=id;scope.pid=w.pid;scope.created=w.created;scope.world=w.world;scope.generation=w.generation;scope.thread=GetCurrentThreadId();scope.module=m;scope.exports=bound_exports;r.scope=id;r.ok=true;r.stage="opaque_scope_owned";return r;
 }
 if(!current_scope(w)){r.stage="scope_epoch_thread";return r;}
 if(w.action!=Create&&(w.caller||w.function||w.count)){r.stage="no_external_target_pointer";return r;}
 if(w.action==Create){r.ok=create(w,nodes,r);return r;}
 if(w.action==Finish){
  for(auto&f:scope.frames)if(f.id&&!metadata_alive(f)){r.stage="cleanup_metadata_retired";return r;}
  for(auto&v:scope.values)destroy_value(v);for(auto&f:scope.frames)destroy_frame(f);scope={};r.ok=true;r.stage="opaque_scope_destroyed";return r;
 }
 if(w.action==DropValue){auto*v=value(w.value);if(!v||!metadata_alive(*v->source)){r.stage="value_owned";return r;}destroy_value(*v);r.ok=true;r.stage="opaque_value_destroyed";return r;}
 Frame*f=frame(w.frame);if(!f||!metadata_alive(*f)){r.stage="frame_owned_metadata";return r;}
 r.target_called=f->called;r.parms=f->parms;r.alignment=f->memory.alignment;r.count=f->top_count;
 if(w.action==DropFrame){if(f->refs){r.stage="opaque_outputs_still_owned";return r;}destroy_frame(*f);r.ok=true;r.stage="frame_destroyed";return r;}
 if(w.action==Call){
  if(f->called||w.node||w.value||w.payload_size){r.stage="call_once";return r;}
  for(uint32_t i=0;i<f->count;i++)if(!f->nodes[i].wire.parent&&f->nodes[i].wire.role==Input&&!f->nodes[i].written){r.stage="required_input_unset";return r;}
  if(!pointer(f->caller)||!pointer(f->function)||!unchanged_layout(*f)){r.stage="target_or_layout_retired";return r;}
  f->called=true;r.target_called=true;scope.exports.process_event(reinterpret_cast<void*>(f->caller),reinterpret_cast<void*>(f->function),f->memory.data);r.ok=true;r.stage="original_ProcessEvent_returned";return r;
 }
 if(!w.node||w.node>f->count){r.stage="actual_property_node";return r;}
 Node&n=f->nodes[w.node-1];const auto&top=f->nodes[n.top];uint8_t*data=f->memory.data+n.absolute;
 if(w.action==CheckCopy){
  auto*src=frame(w.value);if(f->called||top.wire.role!=Input||!src||src->called||!w.kind||w.kind>src->count||!metadata_alive(*src)||w.payload_size){r.stage="precall_copy_binding";return r;}
  const auto&source=src->nodes[w.kind-1];if(source.wire.parent||source.wire.role==Input||!scope.exports.same(reinterpret_cast<void*>(n.wire.property),reinterpret_cast<void*>(source.wire.property))){r.stage="precall_actual_SameType";return r;}
  r.ok=true;r.stage="actual_output_input_types_compatible";return r;
 }
 if(w.action==Set){
  for(uint32_t parent=n.wire.parent;parent;parent=f->nodes[parent-1].wire.parent)if(f->nodes[parent-1].array_dim!=1){r.stage="static_array_requires_complete_opaque_copy";return r;}
  Value*v=nullptr;
  if(w.value){v=value(w.value);if(!v||v->source!=f||!descendant(*f,w.node,v->node)){r.stage="opaque_value_property_source";return r;}data=v->memory.data+(n.absolute-f->nodes[v->node-1].absolute);}
  else if(f->called||top.wire.role!=Input){r.stage="input_frame_not_writable";return r;}
  r.ok=set_primitive(*f,n,data,w,payload,r);if(r.ok){if(!v)f->nodes[n.top].written=true;r.stage="typed_property_written";}else if(std::strcmp(r.stage,"request")==0)r.stage="typed_property_input";return r;
 }
 if(w.action==Copy){
  auto*v=value(w.value);if(f->called||top.wire.role!=Input||!v||!metadata_alive(*v->source)||!scope.exports.same(reinterpret_cast<void*>(n.wire.property),reinterpret_cast<void*>(v->source->nodes[v->node-1].wire.property))){r.stage="opaque_actual_SameType";return r;}
  scope.exports.copy(reinterpret_cast<void*>(n.wire.property),data,v->memory.data);f->nodes[n.top].written=true;r.ok=true;r.stage="opaque_complete_value_copied";return r;
 }
 if(!f->called||n.wire.parent||n.wire.role==Input){r.stage="actual_output_required";return r;}
 if(w.action==Take){
  Value*dst=nullptr;for(auto&v:scope.values)if(!v.id){dst=&v;break;}if(!dst){r.stage="opaque_value_capacity";return r;}
  Value local{};local.id=token();local.source=f;local.node=w.node;
  if(!local.id||value(local.id)||frame(local.id)||!local.memory.allocate(n.size,n.alignment)){r.stage="opaque_value_allocation";return r;}
  scope.exports.initialize(reinterpret_cast<void*>(n.wire.property),local.memory.data);scope.exports.copy(reinterpret_cast<void*>(n.wire.property),local.memory.data,data);*dst=local;++f->refs;r.value=dst->id;r.ok=true;r.stage="non_POD_output_owned";return r;
 }
 if(w.action==Read){
  void*p=reinterpret_cast<void*>(n.wire.property);r.kind=Kind(n.wire.kind);if(n.array_dim!=1){r.stage="output_array_requires_opaque";return r;}
  switch(r.kind){case Bool:r.bool_value=scope.exports.get_bool(p,data);break;case Signed:r.signed_value=scope.exports.get_signed(p,data);break;case Unsigned:r.unsigned_value=scope.exports.get_unsigned(p,data);break;case Real:r.real_value=scope.exports.get_real(p,data);if(!std::isfinite(r.real_value)){r.stage="nonfinite_output";return r;}break;case Object:r.unsigned_value=reinterpret_cast<uintptr_t>(scope.exports.get_object(p,data));break;default:r.stage="non_POD_output_requires_opaque";return r;}
  r.ok=true;r.stage="typed_actual_output";return r;
 }
 r.stage="action";return r;
}
void output(const std::wstring&root,const Wire&w,const Result&r){
 char bytes[4096]{};size_t used=0;auto append=[&](const char*format,...){if(used>=sizeof bytes)return;va_list a;va_start(a,format);int n=std::vsnprintf(bytes+used,sizeof bytes-used,format,a);va_end(a);if(n<0||size_t(n)>=sizeof bytes-used){used=sizeof bytes;return;}used+=n;};
 append("{\"kind\":\"opaque_dynamic_parameter_frame\",\"v\":1,\"request\":\"0x%llx\",\"action\":%u,\"pid\":%u,\"process_created_filetime\":\"%llu\",\"world\":\"0x%llx\",\"realm_generation\":%llu,\"ok\":%s,\"stage\":\"%s\",\"scope\":\"0x%llx\",\"frame\":\"0x%llx\",\"value\":\"0x%llx\",\"target_called\":%s,\"parms_size\":%u,\"allocation_alignment\":%u,\"parameter_count\":%u,\"value_kind\":%u",(unsigned long long)w.request,w.action,w.pid,(unsigned long long)w.created,(unsigned long long)w.world,(unsigned long long)w.generation,r.ok?"true":"false",r.stage,(unsigned long long)r.scope,(unsigned long long)r.frame,(unsigned long long)r.value,r.target_called?"true":"false",r.parms,r.alignment,r.count,r.kind);
 if(r.ok&&w.action==Set&&r.name_observed)append(",\"input_name_comparison_index\":%u,\"input_name_number\":%d",r.name_comparison_index,r.name_number);
 if(r.ok&&w.action==Read){switch(r.kind){case Bool:append(",\"scalar\":%s",r.bool_value?"true":"false");break;case Signed:append(",\"scalar_decimal\":\"%lld\"",(long long)r.signed_value);break;case Unsigned:append(",\"scalar_decimal\":\"%llu\"",(unsigned long long)r.unsigned_value);break;case Real:append(",\"scalar\":%.17g",r.real_value);break;case Object:append(",\"object_address\":\"0x%llx\"",(unsigned long long)r.unsigned_value);break;default:break;}}
 append("}");if(used>=sizeof bytes)return;FILE*f=_wfopen((root+L"dynamic-parameter-frame-result.json").c_str(),L"wb");if(f){std::fwrite(bytes,1,used,f);std::fclose(f);}
}
}
extern "C" __declspec(dllexport) int palcraft_dynamic_parameter_frame_v1(void*){
 using namespace palcraft_dynamic;
 if(palcraft_paths::executable_role()!=palcraft_paths::Role::client||InterlockedCompareExchange(&busy,1,0))return 0;
 const auto root=palcraft_paths::io_root();if(root.empty()){InterlockedExchange(&busy,0);return 0;}
 Wire w{};NodeWire nodes[MaxNodes]{};uint8_t payload[MaxPayload]{};Result r{};
 FILE*f=_wfopen((root+L"dynamic-parameter-frame-request.bin").c_str(),L"rb");
 if(f){bool valid=std::fread(&w,1,sizeof w,f)==sizeof w&&!std::memcmp(w.magic,"PALDFM01",8)&&w.version==1&&w.count<=MaxNodes&&w.payload_size<=MaxPayload;
  valid=valid&&std::fread(nodes,sizeof(NodeWire),w.count,f)==w.count&&std::fread(payload,1,w.payload_size,f)==w.payload_size&&std::fgetc(f)==EOF;std::fclose(f);
  if(valid)r=perform(w,nodes,payload);else r.stage="request_format";output(root,w,r);
 }
 InterlockedExchange(&busy,0);return 0;
}
// Do not call UObject/property destruction under the loader lock. The original
// Lua owner finishes its scope synchronously before normal stop/unload.
BOOL APIENTRY DllMain(HMODULE,DWORD,LPVOID){return TRUE;}
