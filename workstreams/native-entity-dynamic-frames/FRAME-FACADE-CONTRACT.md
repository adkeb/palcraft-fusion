116/source/client/dynamic_parameter_frame.lua 与独立DLL拟议导出 palcraft_dynamic_parameter_frame_v1 配对。此目录是source-only，未编译/加载/调用。原512帧、110 DLL、115 metadata源码保持不变。117使用下列固定接口接原实体路径；没有新RPC、timer或任意地址参数接口。

```lua
local dynamic = dofile(approved_frame_source).new{
 json=J, paths=P, realm=realm, permissions=permissions,
 dll_path=P.bridge..'PalCraftDynamicFrame-v1.dll',
 targets={
  character_setup={object=original_database,function_object=actual_setup,
   full_name=actual_setup:GetFullName(),tag=2,output_arguments={[4]=true},
   expected_arguments=4,verify_owner=original_entity_closure_verifier},
  character_spawn={object=original_manager,function_object=actual_spawn,
   full_name=actual_spawn:GetFullName(),tag=3,expected_arguments=3,
   verify_owner=original_entity_closure_verifier}},
 metadata=function(id,target,proof)return current_owned_metadata_inspector.inspect(id)end}

local genuine_handle=dynamic.run(function(session)
 local setup=session.create('character_setup')
 local spawn=session.create('character_spawn')
 setup:set(1,species):set(2,level):set(3,ZERO)
 spawn:set(2,original_spawn_parameters):set(3,nil)
 session.assert_copy_compatible(spawn,1,setup,4)
 setup:call()
 assert(setup:read()==true,'Native Setup rejected species')
 local save=setup:take(4) -- An owned token, never a serialized save struct.
 save:set({'NickName'},nickname):set({'FilteredNickName'},nickname):set({'IsPlayer'},false)
 spawn:set(1,save):call()
 return session.resolve_spawn_handle(spawn)
end)
```

上面species/level/ZERO/original_spawn_parameters都是原实体调用已有的实际值，不是本目录生成的玩家身份或world句柄。tag2/3只允许固定SetupSaveParameter/SpawnNewCharacter名字，tag1仅允许K2_GetActorLocation。原当前caller class/super实际ForEachFunction证明UFunction成员归属。metadata provider必须返回109/115当前epoch的真实getter结果；创建frame时核PID、FILETIME、world、generation、caller/function地址、完整名字及每个实际属性的顺序、地址和名字。旧raw跨进程/epoch不可用。已知原调用decl非return参数数量4/3和setup out参数编号4作为源契约；实际metadata不符则runtime-required，不能猜offset后继续。

session.create(id)返回frame。frame:set(arg,value)的arg为真实ForEachProperty顺序排除actual ReturnOffset对应的return参数后得到的decl编号。Cpp同时核完整top参数数==actualNumParms、return角色==actualReturnOffset；不臆造CPF数值mask。output_arguments由固定原源调用的owner目录给出，不从外部packet或数据文件生成。set支持实际Bool、Int8/16/32/64、Byte/UInt16/32/64（Lua可精确表示的非负integer）、Float/Double、Enum底层numeric、同world UObject、Name/Str native ImportText和按真实UScriptStruct字段名的table。未知非POD可显式nil使用native初始化默认值，或输入同scope opaque value；不是raw字节复制。所有required input须显式设置才允许Call。static-array子元素逐字段修改不开放，整值opaque CopyCompleteValue仍保留全部元素。递归元数据树最多512nodes、深度16；不可表达字段会拒绝，不能缩小原生参数内容凑通过。

frame:call()使用已保存的frame token。Cpp的ProcessEvent实现只从精确旧UE4SS模块的已证明导出取得，不接收外部ProcessEvent代码指针；仅Create时接收原Lua owner刚验证的UObject/UFunction metadata handles，之后Call/Set/Copy/Read/Destroy均不接受caller/function地址。Native scope绑定真实PID/creation、world/generation、首次原GameThread线程ID，每个command核同一实际线程/进程/module。Call前再次读取actualParmsSize/Num/ReturnOffset/function alignment及各property offset/size/arrayDim/elementSize/alignment/flags，变化即拒绝。

frame:read()读取实际return；frame:read(arg)读取显式out参数。Bool/Real返回实际Lua标量，integer返回精确decimal字符串，UObject返回实际native output address字符串，仅作内部真实wrapper lookup，不能构造fake handle。非POD应frame:take()或take(arg)，返回同scope的opaque value。take按源property实际size/alignment独立分配并InitializeValue+CopyCompleteValue；value:set(path,item)使用实际源FStructProperty GetStruct的字段树，不解释TArray/FString/TMap内存布局。frame:set(arg,value)通过实际FProperty::SameType后在已经初始化的目标值上CopyCompleteValue。跨scope/value类型不匹配被拒绝。

session.resolve_spawn_handle(frame)只接受已call的tag3原frame，读取实际Object return，然后通过原UE4SS FindAllOf('PalIndividualCharacterHandle')取得真正userdata、核对应地址和cached真实PalIndividualCharacterHandle类型。没有外部address/class输入、UObject总表dump、new wrapper或new spawn。handle本身可能worldless，因此以已执行的原manager函数return来源和再次owned proof证明；117原configure仍对实际actor调用current_authority/HasAuthority。查找未能取得真wrapper时不能重spawn补齐。

dynamic.run(body)必须完整处于一个原GameThread回调，不yield、不把opaque token跨callback保存。它先开启scope，body结束或Lua错误后自动先Destroy所有复制out value，再逆序Destroy完整top frame property，最后VirtualFree；属性children从未重复Initialize/Destroy。销毁时Lua仍root原UObject/UFunction/FProperty/UScriptStruct userdata。允许realm退休后使用已捕获的scope身份做纯owned-storage cleanup，绝不因此执行目标。module/metadata退休时无法安全销毁会返回明确错误并保留scope，不假称释放成功。公开frame/value release也按同一顺序限制源frame不能早于尚存value销毁。

call_attempted在发调用前置true，native called也在ProcessEvent前置true。同frame不会再次调用；若native call后的文件结果、metadata回复或wrapper lookup不确定，body抛错且清理owned数据，没有自动重投。117必须保留原请求uncertain，避免原实体缺body下一tick自动创建同一角色。native result的target_called如实际Call则true，其它动作如Read/Take可反映该frame已实际调用；本次source-only记录中从未调用，不能固定伪造运行时false。

wire固定112B little-endian PALDFM01 header，Create附≤512个24B node（actualproperty u64,parent/kind/role/reserved u32），Set附≤4096B payload。所有token按u64原bit pattern和hex字符串跨边界，不把opaque数据/地址结构转JSON。结果≤4096B，只含actual生命周期、tokens、stage和primitive output；DLL/io_root与P.bridge使用同一真实owned客户端目录。module hash/exports只在首次live module/process binding读取一次20MB旧DLL，以免每个NPC重复读整DLL；每command仍核module存续和真实process epoch。

实际113唯一metadata证据只证明getter ABI：epoch4552:134361736270003670，POD Parms24/Num1/Return0/ReturnValue24 alignment8、target_called=false。没有Initialize/Copy/Destroy/ProcessEvent成功证据。Setup/Spawn actual布局和参数类型仍等待115唯一metadata主流程；没有本次microfixture/compile/runtime测试。
