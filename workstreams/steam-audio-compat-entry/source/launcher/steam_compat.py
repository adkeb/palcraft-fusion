"""Optional Steam-only CrossOver compatibility entry; never launches PalCraft Game."""
import argparse
import json
import os
import subprocess
import sys
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from installer.core import PlayerError, digest, fail, get_state, owned_path, validate_profile
from launcher.runtime import bottle_plan


COMPAT = 'disable-coreaudio'
SUPPORTED_WINE_SHA256 = '04da13c940c57919334520f2fee4adb2186edb41904faf8f86647a0a03114953'
STEAM_WINDOWS = r'C:\Program Files (x86)\Steam\steam.exe'
WORKDIR_WINDOWS = r'C:\Program Files (x86)\Steam'
NOTICE = ('若所选 bottle 中 Steam 已打开，本次 override 不会改变既有 Steam。'
          '请先通过 Steam 正常退出，再使用此入口；此入口不会杀进程或自动重启 Steam。')


def compatibility_plan(root, bottle, compat):
    root = Path(root).absolute()
    state = get_state(root)
    profile = validate_profile(state['profile'], root)
    if not state.get('installed'):
        fail('STEAM_COMPAT_INSTALL', '请使用已安装的个人玩家目录。')
    if (compat != COMPAT or profile['platform'] != 'crossover'
            or profile.get('bottle_mode') != 'existing-selected'):
        fail('STEAM_COMPAT_CONFIG', '此兼容入口仅支持显式选择的既有 CrossOver win64 bottle。',
             '使用正常配置入口选择已有合法 Steam 环境；不会猜测或切换当前 bottle。')
    if bottle != profile['bottle_name']:
        fail('STEAM_COMPAT_BOTTLE', '命令中选择的 bottle 与本玩家配置不一致。',
             '显式填写本玩家配置中的 bottle_name；此入口不会切换到其他 bottle。')
    bottle_plan(root)  # Reuse the normal launcher's read-only architecture/path checks.
    wine = Path(profile['crossover_app']) / 'Contents/SharedSupport/CrossOver/bin/wine'
    if not wine.is_file() or digest(wine) != SUPPORTED_WINE_SHA256:
        fail('STEAM_COMPAT_RUNTIME', '当前 CrossOver 官方 Wine 入口尚未在此兼容方式下验证。',
             '使用正常 Steam 启动方式；新版本需先验证官方 CLI 等价性，再更新本入口的版本范围。')
    bottle_root = Path(profile['bottle_root'])
    steam = bottle_root / 'drive_c/Program Files (x86)/Steam/steam.exe'
    for path in (steam, *steam.parents):
        if path == bottle_root:
            break
        if path.is_symlink():
            fail('STEAM_COMPAT_PATH', 'Steam 路径经由链接，不能确认属于所选 bottle。')
    if not steam.is_file():
        fail('STEAM_COMPAT_MISSING', '所选 bottle 中找不到已验证布局的 Steam.exe。',
             '在所选 CrossOver bottle 中正常安装、登录正版 Steam；不会搜索或接管其他安装。')
    return {'ok': True, 'root': str(root), 'bottle': bottle, 'bottle_root': str(bottle_root),
            'wine': str(wine), 'wine_sha256': SUPPORTED_WINE_SHA256, 'compat': compat,
            'notice': NOTICE, 'login_license_or_offline_ready_checked': False,
            'game_started_or_game_ready_changed': False}


def steam_arguments(plan, cx_log):
    return ['/usr/bin/nice', '-n', '19', plan['wine'], '--bottle', plan['bottle'],
            '--scope', 'private', '--no-update', '--no-gui', '--new-console', '--verbose',
            '--env', 'WINEDLLOVERRIDES=winecoreaudio.drv=', '--debugmsg', '-all,err+all,warn+seh',
            '--cx-log', str(cx_log), '--workdir', WORKDIR_WINDOWS, '--wait-children',
            '--start', STEAM_WINDOWS]


def emit(value):
    print(json.dumps(value, ensure_ascii=False, indent=2), flush=True)


def private_json(path, value):
    temporary = path.with_name(path.name + '.' + uuid.uuid4().hex + '.tmp')
    fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'w', encoding='utf-8') as stream:
        json.dump(value, stream, ensure_ascii=False, indent=2)
        stream.write('\n')
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temporary, path)


def launch(plan, popen=subprocess.Popen):
    root = Path(plan['root'])
    token = uuid.uuid4().hex
    directory = owned_path(root, '.palcraft/steam-compat/' + token)
    directory.mkdir(mode=0o700, parents=True)
    paths = {name: directory / name for name in ('stdout.private.txt', 'stderr.private.txt',
             'wine.cxlog', 'owned-process.private.json')}
    for name in ('stdout.private.txt', 'stderr.private.txt', 'wine.cxlog'):
        fd = os.open(paths[name], os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        os.close(fd)
    arguments = steam_arguments(plan, paths['wine.cxlog'])
    env = os.environ.copy()
    env.update(CX_BOTTLE_PATH=str(Path(plan['bottle_root']).parent), CX_BOTTLE=plan['bottle'])
    for key in ('WINEPREFIX', 'WINEDLLOVERRIDES', 'SteamAppId', 'SteamGameId'):
        env.pop(key, None)
    receipt = {'schema': 1, 'kind': 'palcraft-steam-compat-owned-process-v1', 'token': token,
               'compat': COMPAT, 'bottle': plan['bottle'], 'bottle_root': plan['bottle_root'],
               'requested_argv': arguments, 'wine_sha256': plan['wine_sha256'],
               'manager_pid': os.getpid(), 'started_unix': time.time(), 'phase': 'starting',
               'wait_completed': False, 'exit_code': None,
               'login_license_or_offline_ready_checked': False,
               'game_started_or_game_ready_changed': False}
    private_json(paths['owned-process.private.json'], receipt)
    with paths['stdout.private.txt'].open('ab') as stdout, paths['stderr.private.txt'].open('ab') as stderr:
        try:
            process = popen(arguments, stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr,
                            cwd=str(root), env=env, start_new_session=True)
        except OSError as exc:
            receipt.update(phase='spawn_failed', error=str(exc), ended_unix=time.time())
            private_json(paths['owned-process.private.json'], receipt)
            fail('STEAM_COMPAT_SPAWN', '官方 Steam 兼容启动进程未能创建。',
                 '检查所选 CrossOver 安装；独立诊断目录：' + str(directory))
        receipt.update(phase='waiting', owned_handle_pid=process.pid)
        private_json(paths['owned-process.private.json'], receipt)
        emit({'ok': True, 'phase': 'waiting', 'owned_handle_pid': process.pid,
              'receipt': str(paths['owned-process.private.json']), 'notice': NOTICE,
              'login_license_or_offline_ready_checked': False})
        while True:
            try:
                code = process.wait()  # This exact spawned handle, including official --wait-children.
                break
            except KeyboardInterrupt:
                emit({'ok': False, 'code': 'STEAM_CLOSE_PENDING',
                      'message': '请先在所选 Steam 中正常退出；辅助进程继续等待，不终止 Steam。'})
    receipt.update(phase='exited', wait_completed=True, exit_code=code, ended_unix=time.time())
    private_json(paths['owned-process.private.json'], receipt)
    return {'ok': code == 0, 'phase': 'exited', 'wait_completed': True, 'exit_code': code,
            'receipt': str(paths['owned-process.private.json']),
            'login_license_or_offline_ready_checked': False,
            'game_started_or_game_ready_changed': False}


def start(root, bottle, compat, dry_run=False, popen=subprocess.Popen):
    plan = compatibility_plan(root, bottle, compat)
    if dry_run:
        return {**plan, 'dry_run': True, 'files_written': False, 'processes_started': False}
    return launch(plan, popen=popen)


def main(argv=None):
    parser = argparse.ArgumentParser(description='显式选择的 Steam 音频初始化兼容辅助；不启动 Game。')
    parser.add_argument('--root', required=True)
    parser.add_argument('--bottle', required=True, help='必须与本玩家配置中的名称相同')
    parser.add_argument('--compat', required=True, choices=(COMPAT,))
    parser.add_argument('--dry-run', action='store_true')
    args = parser.parse_args(argv)
    try:
        result = start(args.root, args.bottle, args.compat, args.dry_run)
        emit(result)
        return 0 if result['ok'] else 1
    except PlayerError as exc:
        emit(exc.as_dict())
        return 2
    except OSError as exc:
        emit({'ok': False, 'code': 'STEAM_COMPAT_IO', 'message': str(exc),
              'action': '检查当前玩家目录与本次独立日志；不会结束 Steam 或更换 bottle。'})
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
