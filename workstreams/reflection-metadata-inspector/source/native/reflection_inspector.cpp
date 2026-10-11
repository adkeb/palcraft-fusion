// SOURCE ONLY. No target invocation, parameter-frame allocation or mutation.
// Independent file-wire module; no Unreal/UEPseudo headers or Lua userdata ABI.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wincrypt.h>
#include <cstdint>
#include <cstddef>
#include <cstdio>
#include <cstring>
#include <cstdarg>
#include "windows_paths.hpp"

namespace {
constexpr uint32_t MaxProperties=256;
struct Wire {
 char magic[8];uint32_t version,action;uint64_t request;
 uint32_t pid,properties;uint64_t created,caller,function,world,realm_generation;
};
static_assert(sizeof(Wire)==72&&offsetof(Wire,created)==32);
struct Property {uint64_t address,flags;int32_t offset,size,alignment;bool span=false;};
struct Result {
 bool inspected=false,layout=false;const char* stage="request";uint32_t count=0;
 uint16_t parms=0,return_offset=0;uint8_t num=0;int16_t function_alignment=0;
 Property properties[MaxProperties]{};
};
// Exact named exports selected from old SHA0bb2... DLL, not numeric UE offsets.
using Ref16=const uint16_t*(__fastcall*)(const void*);
using RefSigned16=const int16_t*(__fastcall*)(const void*);
using Ref8=const uint8_t*(__fastcall*)(const void*);
using Ref32=const int32_t*(__fastcall*)(const void*);
using Ref64=const uint64_t*(__fastcall*)(const void*);
using Scalar32=int32_t(__fastcall*)(const void*);
struct Getters {Ref16 parms,ret;Ref8 num;RefSigned16 function_alignment;Ref32 offset;Scalar32 size,alignment;Ref64 flags;};
constexpr uint8_t ExpectedSha[32]={0x0b,0xb2,0xb3,0xfc,0x66,0x64,0x25,0x7b,0xf2,0x64,0xab,0x5d,0x21,0x31,0x1d,0x2c,0x33,0x34,0x07,0x72,0x06,0x52,0xe5,0xc3,0x35,0xaa,0xc6,0xe0,0xe8,0x88,0xf5,0xe4};
bool readable(const void* p,size_t bytes){
 auto current=reinterpret_cast<uintptr_t>(p);if(current<0x10000||bytes>UINTPTR_MAX-current)return false;
 auto end=current+bytes;
 while(current<end){MEMORY_BASIC_INFORMATION info{};
  if(!VirtualQuery(reinterpret_cast<void*>(current),&info,sizeof info)||info.State!=MEM_COMMIT||
   (info.Protect&(PAGE_GUARD|PAGE_NOACCESS))||!(info.Protect&(PAGE_READONLY|PAGE_READWRITE|PAGE_WRITECOPY|PAGE_EXECUTE_READ|PAGE_EXECUTE_READWRITE|PAGE_EXECUTE_WRITECOPY)))return false;
  auto next=reinterpret_cast<uintptr_t>(info.BaseAddress)+info.RegionSize;if(next<=current)return false;current=next;
 }
 return true;
}
bool pointer(uint64_t n){return n>=0x10000&&(n&7)==0&&readable(reinterpret_cast<void*>(n),8);}
template<class T>bool copy_reference(const T* p,T& value){if(!readable(p,sizeof(T)))return false;std::memcpy(&value,p,sizeof(T));return true;}
bool power2(int32_t n){return n>0&&n<=65536&&(n&(n-1))==0;}
uint64_t filetime(FILETIME t){return(uint64_t(t.dwHighDateTime)<<32)|t.dwLowDateTime;}
bool current_process(const Wire&w){
 FILETIME c{},e{},k{},u{};return w.pid==GetCurrentProcessId()&&GetProcessTimes(GetCurrentProcess(),&c,&e,&k,&u)&&w.created==filetime(c);
}
bool fingerprint(HMODULE module){
 wchar_t path[32768]{};DWORD used=GetModuleFileNameW(module,path,32768);if(!used||used>=32768)return false;
 HANDLE file=CreateFileW(path,GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
 if(file==INVALID_HANDLE_VALUE)return false;
 LARGE_INTEGER length{};bool ok=GetFileSizeEx(file,&length)&&length.QuadPart==20080128;
 HCRYPTPROV provider=0;HCRYPTHASH hash=0;
 ok=ok&&CryptAcquireContextW(&provider,nullptr,nullptr,PROV_RSA_AES,CRYPT_VERIFYCONTEXT);
 ok=ok&&CryptCreateHash(provider,CALG_SHA_256,0,0,&hash);
 uint8_t chunk[16384];DWORD count=0;
 while(ok){if(!ReadFile(file,chunk,sizeof chunk,&count,nullptr)){ok=false;break;}if(!count)break;ok=CryptHashData(hash,chunk,count,0)!=FALSE;}
 uint8_t actual[32]{};DWORD size=sizeof actual;
 ok=ok&&CryptGetHashParam(hash,HP_HASHVAL,actual,&size,0)&&size==32&&!std::memcmp(actual,ExpectedSha,32);
 if(hash)CryptDestroyHash(hash);if(provider)CryptReleaseContext(provider,0);CloseHandle(file);return ok;
}
template<class T>bool resolve(HMODULE module,const char* name,T&out){
 auto fn=GetProcAddress(module,name);MEMORY_BASIC_INFORMATION info{};
 if(!fn||!VirtualQuery(reinterpret_cast<void*>(fn),&info,sizeof info)||info.AllocationBase!=module||
  (info.Protect&PAGE_GUARD)||!(info.Protect&(PAGE_EXECUTE|PAGE_EXECUTE_READ|PAGE_EXECUTE_READWRITE|PAGE_EXECUTE_WRITECOPY)))return false;
 out=reinterpret_cast<T>(fn);return true;
}
bool resolve_getters(HMODULE module,Getters&g){
 return resolve(module,"?GetParmsSize@UFunction@Unreal@RC@@QEBAAEBGXZ",g.parms)&&
 resolve(module,"?GetReturnValueOffset@UFunction@Unreal@RC@@QEBAAEBGXZ",g.ret)&&
 resolve(module,"?GetNumParms@UFunction@Unreal@RC@@QEBAAEBEXZ",g.num)&&
 resolve(module,"?GetMinAlignment@UStruct@Unreal@RC@@QEBAAEBFXZ",g.function_alignment)&&
 resolve(module,"?GetOffset_Internal@FProperty@Unreal@RC@@QEBAAEBHXZ",g.offset)&&
 resolve(module,"?GetSize@FProperty@Unreal@RC@@QEBAHXZ",g.size)&&
 resolve(module,"?GetMinAlignment@FProperty@Unreal@RC@@QEBAHXZ",g.alignment)&&
 // _K is the actual exported unsigned-64 reference getter. No enum-width guess.
 resolve(module,"?GetPropertyFlagsBase@FProperty@Unreal@RC@@AEBAAEB_KXZ",g.flags);
}
Result inspect(const Wire&w,const uint64_t*addresses){
 Result r{};r.count=w.properties;
 if(!current_process(w)){r.stage="process_epoch";return r;}
 if(!w.request||!w.realm_generation||!pointer(w.caller)||!pointer(w.function)||!pointer(w.world)){r.stage="owner_pointer";return r;}
 for(uint32_t i=0;i<w.properties;i++){
  if(!pointer(addresses[i])){r.stage="property_pointer";return r;}
  for(uint32_t j=0;j<i;j++)if(addresses[j]==addresses[i]){r.stage="duplicate_property";return r;}
 }
 HMODULE module=GetModuleHandleW(L"UE4SS.dll");if(!module||!fingerprint(module)){r.stage="module_fingerprint";return r;}
 Getters g{};if(!resolve_getters(module,g)){r.stage="getter_export";return r;}
 const void*function=reinterpret_cast<void*>(w.function);
 if(!copy_reference(g.parms(function),r.parms)||!copy_reference(g.ret(function),r.return_offset)||
  !copy_reference(g.num(function),r.num)||!copy_reference(g.function_alignment(function),r.function_alignment)){r.stage="function_metadata_reference";return r;}
 // No flags masks invented here: record all owner-enumerated properties. Local
 // non-parameter fields can make this conservative frame-layout check false.
 r.layout=(r.function_alignment==0||power2(r.function_alignment))&&w.properties==r.num&&
  (r.return_offset==0xffff||r.return_offset<r.parms);
 for(uint32_t i=0;i<w.properties;i++){
  auto&p=r.properties[i];p.address=addresses[i];const void*field=reinterpret_cast<void*>(p.address);
  if(!copy_reference(g.offset(field),p.offset)||!copy_reference(g.flags(field),p.flags)){r.stage="property_metadata_reference";return r;}
  p.size=g.size(field);p.alignment=g.alignment(field);
  p.span=p.offset>=0&&p.size>0&&power2(p.alignment)&&uint32_t(p.offset)<=r.parms&&
   uint32_t(p.size)<=uint32_t(r.parms)-uint32_t(p.offset)&&p.offset%p.alignment==0;
  r.layout=r.layout&&p.span;
 }
 r.inspected=true;r.stage=r.layout?"metadata_observed":"metadata_observed_layout_invalid";return r;
}
void output(const std::wstring&root,const Wire&w,const Result&r){
 char bytes[65536]{};size_t total=0;
 auto append=[&](const char*format,...){
  if(total>=sizeof bytes)return;va_list args;va_start(args,format);int n=std::vsnprintf(bytes+total,sizeof bytes-total,format,args);va_end(args);
  if(n<0||size_t(n)>=sizeof bytes-total){total=sizeof bytes;return;}total+=size_t(n);
 };
 append("{\"kind\":\"reflection_metadata_only\",\"v\":1,\"request\":\"0x%llx\",\"pid\":%u,\"process_created_filetime\":\"%llu\",\"realm_generation\":%llu,\"caller\":\"0x%llx\",\"function\":\"0x%llx\",\"world\":\"0x%llx\",\"inspected\":%s,\"layout_valid\":%s,\"stage\":\"%s\",\"target_called\":false,\"parms_size\":%u,\"num_parms\":%u,\"return_offset\":%u,\"function_alignment\":%d,\"property_count\":%u,\"properties\":[",(unsigned long long)w.request,w.pid,(unsigned long long)w.created,(unsigned long long)w.realm_generation,(unsigned long long)w.caller,(unsigned long long)w.function,(unsigned long long)w.world,r.inspected?"true":"false",r.layout?"true":"false",r.stage,r.parms,r.num,r.return_offset,r.function_alignment,r.count);
 for(uint32_t i=0;i<r.count;i++){const auto&p=r.properties[i];append("%s{\"index\":%u,\"address\":\"0x%llx\",\"offset\":%d,\"size\":%d,\"alignment\":%d,\"flags_hex\":\"0x%016llx\",\"span_valid\":%s}",i?",":"",i+1,(unsigned long long)p.address,p.offset,p.size,p.alignment,(unsigned long long)p.flags,p.span?"true":"false");}
 append("]}");if(total>=sizeof bytes)return;
 FILE*f=_wfopen((root+L"reflection-inspector-result.json").c_str(),L"wb");if(f){std::fwrite(bytes,1,total,f);std::fclose(f);}
}
}
// Proposed NEW export. It is not a capability of any currently installed DLL.
extern "C" __declspec(dllexport) int palcraft_reflection_metadata_inspect_v1(void*){
 if(palcraft_paths::executable_role()!=palcraft_paths::Role::client)return 0;
 const auto root=palcraft_paths::io_root();if(root.empty())return 0;
 Wire wire{};uint64_t addresses[MaxProperties]{};Result result{};
 FILE*f=_wfopen((root+L"reflection-inspector-request.bin").c_str(),L"rb");if(!f)return 0;
 bool valid=std::fread(&wire,1,sizeof wire,f)==sizeof wire&&!std::memcmp(wire.magic,"PALRFM01",8)&&wire.version==1&&wire.action==0&&wire.properties<=MaxProperties;
 valid=valid&&std::fread(addresses,sizeof(uint64_t),wire.properties,f)==wire.properties&&std::fgetc(f)==EOF;std::fclose(f);
 if(valid)result=inspect(wire,addresses);else result.stage="request_format";
 output(root,wire,result);return 0;
}
BOOL APIENTRY DllMain(HMODULE,DWORD,LPVOID){return TRUE;}
