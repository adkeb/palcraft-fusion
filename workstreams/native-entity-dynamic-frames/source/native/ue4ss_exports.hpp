#pragma once
// Exact old-DLL getter ABI, derived from approved109 source; no UE offsets/STL ABI.
#ifndef NOMINMAX
#define NOMINMAX
#endif
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wincrypt.h>
#include <cstdint>
#include <cstddef>
#include <cstring>
namespace palcraft_dynamic {
// Exact named exports selected from old SHA0bb2... DLL, not numeric UE offsets.
using Ref16=const uint16_t*(__fastcall*)(const void*);
using RefSigned16=const int16_t*(__fastcall*)(const void*);
using Ref8=const uint8_t*(__fastcall*)(const void*);
using Ref32=const int32_t*(__fastcall*)(const void*);
using Ref64=const uint64_t*(__fastcall*)(const void*);
using Scalar32=int32_t(__fastcall*)(const void*);
struct Getters {Ref16 parms,ret;Ref8 num;RefSigned16 function_alignment;Ref32 offset,array_dim,element_size;Scalar32 size,alignment;Ref64 flags;};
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
bool current_process(uint32_t pid,uint64_t created){
 FILETIME c{},e{},k{},u{};return pid==GetCurrentProcessId()&&GetProcessTimes(GetCurrentProcess(),&c,&e,&k,&u)&&created==filetime(c);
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
 resolve(module,"?GetArrayDim@FProperty@Unreal@RC@@QEBAAEBHXZ",g.array_dim)&&
 resolve(module,"?GetElementSize@FProperty@Unreal@RC@@QEBAAEBHXZ",g.element_size)&&
 resolve(module,"?GetSize@FProperty@Unreal@RC@@QEBAHXZ",g.size)&&
 resolve(module,"?GetMinAlignment@FProperty@Unreal@RC@@QEBAHXZ",g.alignment)&&
 // _K is the actual exported unsigned-64 reference getter. No enum-width guess.
 resolve(module,"?GetPropertyFlagsBase@FProperty@Unreal@RC@@AEBAAEB_KXZ",g.flags);
}
}
