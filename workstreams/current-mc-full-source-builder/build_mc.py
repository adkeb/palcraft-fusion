#!/usr/bin/env python3
"""Build all pinned author sources offline using user-supplied dependency caches."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import zipfile

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent


def digest(path):
    value = hashlib.sha256()
    with Path(path).open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(block)
    return value.hexdigest()


def pinned(path, expected):
    path = Path(path)
    if not path.is_file() or digest(path) != expected:
        raise ValueError('Missing or different pinned input: ' + path.name)
    return path


def relative(name):
    value = Path(name)
    if value.is_absolute() or '..' in value.parts:
        raise ValueError('Only relative recipe paths are accepted')
    return value


def write_json(path, value):
    Path(path).write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n', encoding='utf8')


def build(args):
    recipe = json.loads(args.recipe.read_text(encoding='utf8'))
    source = args.source.resolve()
    output = args.output.resolve()
    if output.exists():
        raise ValueError('Output already exists; choose a new path')
    found = sorted(p.relative_to(source).as_posix()
                   for root in recipe['source_roots']
                   for p in (source / relative(root)).rglob('*.java'))
    if set(found) != set(recipe['source_members']) or len(found) != recipe['production_source_count']:
        raise ValueError('Provide the complete pinned 106 production Java sources')
    for name, expected in {**recipe['source_members'], **recipe['resource_members']}.items():
        path = source / relative(name)
        if path.is_symlink():
            raise ValueError('Source inputs must be ordinary files')
        pinned(path, expected)
    for root in recipe['source_roots'] + recipe['resource_roots']:
        for path in (source / relative(root)).rglob('*'):
            if path.is_file() and path.suffix.lower() in ('.class', '.jar'):
                raise ValueError('Author source input must not contain compiled classes or JARs')
    jdk = args.jdk.resolve()
    release = (jdk / 'release').read_text(encoding='utf8')
    match = re.search(r'^JAVA_VERSION="([^"]+)"', release, re.MULTILINE)
    if not match or int(match[1].split('.')[0]) < recipe['minimum_JDK_major']:
        raise ValueError('A JDK supporting release25 is required')
    suffix = '.exe' if os.name == 'nt' else ''
    javac, java = jdk / ('bin/javac' + suffix), jdk / ('bin/java' + suffix)
    if not javac.is_file() or not java.is_file():
        raise ValueError('Provide a JDK home with javac and java')
    pinned(args.fabric_api, recipe['fabric_api_distribution']['sha256'])
    pinned(args.websocket, recipe['embedded_websocket']['sha256'])
    websocket_license = args.websocket_license.read_bytes()
    if b'Permission is hereby granted' not in websocket_license or b'THE SOFTWARE IS PROVIDED' not in websocket_license:
        raise ValueError('Provide the complete original Java-WebSocket MIT LICENSE')
    helper = pinned(HERE / relative(recipe['compile_helper']['source']), recipe['compile_helper']['sha256'])
    if args.work_dir:
        work = args.work_dir.resolve()
        if work.exists():
            raise ValueError('Work directory must be new; old compiled output is never accepted')
        work.mkdir(parents=True)
    else:
        work = Path(tempfile.mkdtemp(prefix='palcraft-fresh-source-'))
    commands = []
    receipt = {
        'schema': 1, 'ok': False, 'source_count': len(found), 'java_version': match[1],
        'recorded_JDK_version': recipe['recorded_JDK_version'],
        'recorded_JDK_version_matched': match[1] == recipe['recorded_JDK_version'],
        'recipe_sha256': digest(args.recipe), 'production_javac_invocations': 0,
        'old_project_class_or_JAR_input': False, 'old_project_class_byte_reuse': 0,
        'network_downloads': False, 'game_or_runtime_actions': False,
        'compile_only_overlay_packaged': False, 'entire_historical_JAR_byte_reproduced': False,
        'actual_commands': commands,
    }
    environment = os.environ.copy()
    for key in ('JAVA_TOOL_OPTIONS', 'JDK_JAVA_OPTIONS', '_JAVA_OPTIONS', 'CLASSPATH'):
        environment.pop(key, None)
    environment['JAVA_TOOL_OPTIONS'] = ' '.join(recipe['JVM_options'])
    if hasattr(os, 'nice'):
        os.nice(19)

    def run(label, command):
        started = time.time()
        process = subprocess.Popen(command, cwd=work, env=environment,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        stdout, stderr = process.communicate()
        (work / (label + '.stdout.txt')).write_text(stdout, encoding='utf8')
        (work / (label + '.stderr.txt')).write_text(stderr, encoding='utf8')
        commands.append({'stage': label, 'pid': process.pid, 'actual_wait_completed': True,
                         'started_unix': started, 'completed_unix': time.time(),
                         'exit_code': process.returncode})
        write_json(work / 'build-receipt.json', receipt)
        print(label + ': exit ' + str(process.returncode), flush=True)
        if process.returncode:
            raise RuntimeError(stderr)

    try:
        dependencies = work / 'dependencies'
        dependencies.mkdir()
        classpath = []
        with zipfile.ZipFile(args.fabric_api) as fabric:
            for item in recipe['classpath']:
                kind = item['root']
                if kind == 'minecraft':
                    path = args.minecraft.resolve()
                elif kind == 'libraries':
                    path = args.libraries.resolve() / relative(item['relative'])
                elif kind == 'websocket':
                    path = args.websocket.resolve()
                elif kind == 'fabric-api':
                    data = fabric.read(item['relative'])
                    if hashlib.sha256(data).hexdigest() != item['sha256']:
                        raise ValueError('Fabric nested dependency differs')
                    path = dependencies / relative(item['relative'])
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(data)
                else:
                    raise ValueError('Unknown dependency source')
                classpath.append(pinned(path, item['sha256']))
        asm = next(p for p in classpath if p.name == 'asm-9.10.1.jar')
        helper_classes = work / 'helper'
        helper_classes.mkdir()
        overlay = work / 'compile-only-interface.jar'
        run('compile_helper', [str(javac), '-J-Xmx128m', '-J-Djava.io.tmpdir=' + str(work), '-classpath', str(asm),
                               '-d', str(helper_classes), str(helper)])
        run('create_compile_interface', [str(java), '-Xmx128m', '-Djava.io.tmpdir=' + str(work), '-classpath',
                                        os.pathsep.join((str(helper_classes), str(asm))),
                                        'FabricCompileInterfaces', str(args.minecraft.resolve()), str(overlay)])
        with zipfile.ZipFile(overlay) as archive:
            if set(archive.namelist()) != set(recipe['compile_only_game_entries']):
                raise ValueError('Unexpected compile-only game interface contents')
        classes = work / 'classes'
        classes.mkdir()
        receipt['production_javac_invocations'] = 1
        run('compile_all_sources', [str(javac), '-J-Xmx512m', '-J-Djava.io.tmpdir=' + str(work), *recipe['javac_flags'],
                                    '-classpath', os.pathsep.join(str(p) for p in [overlay, *classpath]),
                                    '-d', str(classes), *[str(source / n) for n in found]])
        payload = {p.relative_to(classes).as_posix(): p.read_bytes() for p in classes.rglob('*.class')}
        if len(payload) != recipe['expected_project_class_count'] or any(
                not n.startswith('dev/rehan/passthrough/') for n in payload):
            raise ValueError('Unexpected fresh project class inventory')
        receipt['fresh_generated_project_classes'] = len(payload)
        for root in recipe['resource_roots']:
            folder = source / relative(root)
            for p in folder.rglob('*'):
                if p.is_file():
                    member = p.relative_to(source).as_posix()
                    if member not in recipe['resource_members']:
                        raise ValueError('Unexpected author resource: ' + p.name)
                    name = p.relative_to(folder).as_posix()
                    if name in payload and payload[name] != p.read_bytes():
                        raise ValueError('Resource collision')
                    payload[name] = p.read_bytes()
        metadata = json.loads((source / 'src/main/resources/fabric.mod.json').read_text(encoding='utf8'))
        payload['META-INF/MANIFEST.MF'] = ('Manifest-Version: 1.0\r\nImplementation-Title: PalCraft MC Bridge\r\n'
                                        'Implementation-Version: ' + metadata['version'] + '\r\n\r\n').encode('utf8')
        payload[recipe['embedded_websocket']['entry']] = args.websocket.read_bytes()
        payload['META-INF/LICENSE-PalCraft.txt'] = (HERE / 'LICENSE').read_bytes()
        payload['META-INF/LICENSE-Java-WebSocket.txt'] = websocket_license
        payload['META-INF/THIRD-PARTY-NOTICES.md'] = (HERE / 'THIRD-PARTY-NOTICES.md').read_bytes()
        if any(n.startswith(('net/minecraft/', 'FabricCompileInterfaces')) for n in payload):
            raise ValueError('Compile-only game or helper class must not enter runtime output')
        output.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(output, 'x', compression=zipfile.ZIP_DEFLATED) as archive:
            for name in sorted(payload):
                info = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                info.create_system = 3
                info.external_attr = 0o100644 << 16
                archive.writestr(info, payload[name])
        receipt.update(ok=True, runtime_entries=len(payload), output_sha256=digest(output),
                       output_bytes=output.stat().st_size, output_name=output.name,
                       fresh_full_source_compilation_completed=True)
        write_json(output.with_suffix('.build.json'), receipt)
        return receipt
    except Exception as error:
        receipt['error'] = str(error)
        raise
    finally:
        write_json(work / 'build-receipt.json', receipt)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--recipe', type=Path, default=HERE / 'build_recipe.json')
    parser.add_argument('--source', type=Path, required=True, help='Complete author source root containing src/')
    for name in ('jdk', 'minecraft', 'libraries', 'fabric-api', 'websocket', 'websocket-license', 'output'):
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--work-dir', type=Path, help='New empty work directory; retains local compiler logs')
    args = parser.parse_args()
    try:
        result = build(args)
    except (OSError, ValueError, RuntimeError, KeyError, zipfile.BadZipFile) as error:
        parser.exit(1, 'Source build failed: ' + str(error) + '\n')
    print(json.dumps({k: v for k, v in result.items() if k != 'actual_commands'}, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
