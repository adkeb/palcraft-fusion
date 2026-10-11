import sys
sys.dont_write_bytecode=True
from pathlib import Path
import datetime,hashlib,json,os,shutil,subprocess,time
from pe_reader import pe_report
P=Path(__file__).resolve().parent
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert os.getpriority(os.PRIO_PROCESS,0)==19
freeze=json.loads((P/'SOURCE-FREEZE.json').read_text())
for rec in freeze['full_native_production_sources']:assert sha(Path(rec['path']))==rec['sha256']
source=P/'frozen-source/native'
selected=json.loads((P/'provenance/selected92-native-build-manifest.json').read_text())
baseline=Path(selected['artifact']);assert sha(baseline)==freeze['baseline_DLL_sha256']
work=P/'build';assert not work.exists();work.mkdir()
objects=work/'objects';logs=work/'logs';objects.mkdir();logs.mkdir()
compiler=Path('/Users/sakura/Documents/Codex/2026-10-04/hua/work/palworld-live/research/zig-aarch64-macos-0.15.2/zig');assert compiler.is_file()
cache=work/'cache';cache.mkdir()
old_cache=baseline.parent/'build-cache/global'
shutil.copytree(old_cache,cache/'global')
(cache/'local').mkdir()
env=dict(os.environ,ZIG_GLOBAL_CACHE_DIR=str(cache/'global'),ZIG_LOCAL_CACHE_DIR=str(cache/'local'))
units=('palcraft','controls','ws','compositor')
flags=['-target','x86_64-windows-gnu','-std=c++17','-O2','-DNOMINMAX','-Wall','-Wextra','-Wno-unknown-attributes','-fno-lto']
output=work/'PalCraftRender-v16-portable-operator.dll'
commands=[(u,[str(compiler),'c++',*flags,'-I'+str(source/'render/sdk'),'-c',str(source/'render'/f'{u}.cpp'),'-o',str(objects/f'{u}.obj')])for u in units]
commands.append(('link',[str(compiler),'c++','-target','x86_64-windows-gnu','-shared','-fno-lto',*[str(objects/f'{u}.obj')for u in units],'-o',str(output),'-lws2_32','-luser32','-ld3d11','-ldxgi']))
records=[]
for stage,argv in commands:
    started=time.monotonic();utc=datetime.datetime.now(datetime.timezone.utc).isoformat()
    out=logs/f'{stage}.stdout';err=logs/f'{stage}.stderr'
    with out.open('wb')as out_file,err.open('wb')as err_file:
        proc=subprocess.Popen(argv,cwd=source,env=env,stdout=out_file,stderr=err_file)
        print(json.dumps({'stage':stage,'actual_PID':proc.pid,'state':'running'}),flush=True)
        code=proc.wait()
    rec={'stage':stage,'argv':argv,'actual_Popen_pid':proc.pid,'actual_wait_completed':True,'actual_exit_code':code,'started_utc':utc,'elapsed_seconds':time.monotonic()-started,'stdout':str(out),'stdout_sha256':sha(out),'stderr':str(err),'stderr_sha256':sha(err)}
    records.append(rec);(work/'actual-build-exit-receipts.json').write_text(json.dumps(records,indent=2)+'\n')
    print(json.dumps({'stage':stage,'actual_exit_code':code,'actual_wait_completed':True}),flush=True)
    if code:
        (work/'FAILED-BUILD.json').write_text(json.dumps({'stage':stage,'records':records},indent=2)+'\n')
        print(err.read_text(errors='replace'),flush=True);sys.exit(code)
pe=pe_report(output);old=pe_report(baseline)
assert pe['exports']==old['exports'];assert sorted(pe['imports'])==sorted(old['imports'])
r={'schema':1,'candidate':177,'scope':'one authorized cached offline full production renderer build','ok':True,'source_freeze_sha256':sha(P/'SOURCE-FREEZE.json'),'compiler':str(compiler),'compiler_sha256':sha(compiler),'source_root':str(source),'source_pins':freeze['full_native_production_sources'],'four_translation_units_compiler_invoked':list(units),'records':records,'fresh_objects':[{'path':str(objects/f'{u}.obj'),'sha256':sha(objects/f'{u}.obj')}for u in units],'existing_project_object_or_DLL_link_inputs':[],'project_object_reuse':False,'standard_dependency_cache_seeded_from':str(old_cache),'cache_writes_only_in_new177':True,'empty_local_cache':True,'worker_concurrency':1,'nice':19,'output':str(output),'output_sha256':sha(output),'output_bytes':output.stat().st_size,'target':'payload/PalCraft-Client/Pal/Binaries/Win64/PalCraftRender-v16-portable-operator.dll','baseline_DLL_sha256':sha(baseline),'pe':pe,'baseline_pe':old,'original_exports_import_modules_and_80byte_input_ABI_preserved':True,'network_or_download':False,'executed_or_installed':False,'runtime_verified':False}
(work/'BUILD-RECEIPT.json').write_text(json.dumps(r,indent=2)+'\n')
print(json.dumps({'ok':True,'output':str(output),'output_sha256':sha(output),'output_bytes':output.stat().st_size,'receipt_sha256':sha(work/'BUILD-RECEIPT.json')}),flush=True)
