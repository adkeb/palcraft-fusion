"""Source guard checks and a real harmless child wait, never Wine/Steam/Game."""
import contextlib
import hashlib
import importlib.util
import io
import json
import os
import stat
import subprocess
import sys
from pathlib import Path

home = Path(__file__).resolve().parent
sys.path.insert(0, str(home / 'baseline'))
source = home / 'source/launcher/steam_compat.py'
spec = importlib.util.spec_from_file_location('steam_compat_under_test', source)
entry = importlib.util.module_from_spec(spec)
spec.loader.exec_module(entry)
from installer.core import atomic_json

fixture = home / 'fixture'
fixture.mkdir(exist_ok=False)
root = fixture / '中文 玩家 root'
bottle = fixture / 'bottles/fixture-selected'
app = fixture / 'CrossOver.app'
runtime = app / 'Contents/SharedSupport/CrossOver/bin'
runtime.mkdir(parents=True)
(runtime / 'cxbottle').write_text('Fixture only; never executed.\n')
wine = runtime / 'wine'
wine.write_text('Unsupported fixture vendor entry; never executed.\n')
(bottle / 'dosdevices').mkdir(parents=True)
(bottle / 'dosdevices/z:').symlink_to('/')
(bottle / 'cxbottle.conf').write_text('WineArch=win64\n')
uuid = '11111111-1111-1111-1111-111111111111'
profile = {'schema': 1, 'platform': 'crossover', 'crossover_app': str(app),
           'bottle_mode': 'existing-selected', 'bottle_root': str(bottle),
           'bottle_name': bottle.name, 'pal_entry_mode': 'singleplayer',
           'connection': {'transport': 'local', 'mode': 'strict-player',
               'remote_ports': {'udp_tcp': 18321, 'mc_ws': 25599, 'mc_server': 25567, 'hud': 25603},
               'local_ports': {'mc_ws': 25609}, 'server_session_id': 'fixture-no-runtime-session',
               'world_origin': {'X': 0, 'Y': 0, 'Z': 0},
               'identity': {'world_id': 'fixture-world', 'pal_uid': 'fixture-pal',
                            'mc_name': 'Fixture', 'mc_uuid': uuid},
               'frame_mapping': 'Local\\MCPassthroughFrame-' + uuid}}
atomic_json(root / '.palcraft/owner.json', {'schema': 1, 'kind': 'palcraft-player-owned-root',
    'root': str(root), 'id': 'fixture-only'})
atomic_json(root / '.palcraft/state.json', {'schema': 1, 'installed': True, 'profile': profile})
protected = {root / 'PalCraft-Client-User/Saved/SaveGames/fixture-only.sav': b'FIXTURE USER SAVE\n',
             root / 'PalCraft-Client/Pal/Saved/SaveGames/fixture-only.sav': b'FIXTURE CLIENT SAVE\n'}
for path, content in protected.items():
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content)
protected[root / '.palcraft/state.json'] = (root / '.palcraft/state.json').read_bytes()
protected[bottle / 'cxbottle.conf'] = (bottle / 'cxbottle.conf').read_bytes()
spawn_attempts = []


def forbid_spawn(*args, **kwargs):
    spawn_attempts.append(args)
    raise AssertionError('A rejected configuration must never reach Popen')


errors = {}
for name, selected in (('wrong_bottle', 'not-configured'), ('unsupported_runtime', bottle.name)):
    try:
        entry.start(root, selected, entry.COMPAT, popen=forbid_spawn)
        raise AssertionError('Expected configuration rejection')
    except entry.PlayerError as exc:
        errors[name] = exc.as_dict()
assert errors['wrong_bottle']['code'] == 'STEAM_COMPAT_BOTTLE'
assert errors['unsupported_runtime']['code'] == 'STEAM_COMPAT_RUNTIME'
assert not spawn_attempts and not (root / '.palcraft/steam-compat').exists()
before_env = os.environ.copy()
children = []
harmless_argv = [sys.executable, '-c', 'import sys; sys.exit(23)']


def harmless_popen(requested_argv, **kwargs):
    # Only the process factory is supplied for this API test; it starts a real
    # harmless Python child. The candidate's own launch/wait/receipt code runs.
    process = subprocess.Popen(harmless_argv, **kwargs)
    children.append(process)
    return process


wait_plan = {'root': str(root), 'bottle': bottle.name, 'bottle_root': str(bottle),
             'wine': str(wine), 'wine_sha256': entry.SUPPORTED_WINE_SHA256, 'compat': entry.COMPAT}
with contextlib.redirect_stdout(io.StringIO()):
    result = entry.launch(wait_plan, popen=harmless_popen)
receipt_path = Path(result['receipt'])
receipt = json.loads(receipt_path.read_text())
assert len(children) == 1 and children[0].returncode == 23
assert result['wait_completed'] and result['exit_code'] == 23 and not result['ok']
assert receipt['owned_handle_pid'] == children[0].pid and receipt['exit_code'] == 23
assert receipt['wait_completed'] and not receipt['login_license_or_offline_ready_checked']
assert not receipt['game_started_or_game_ready_changed'] and os.environ == before_env
assert all(path.read_bytes() == content for path, content in protected.items())
assert all(stat.S_IMODE(path.stat().st_mode) == 0o600 for path in receipt_path.parent.iterdir())
checks = {'wrong_bottle_rejected_before_Popen': errors['wrong_bottle']['code'] == 'STEAM_COMPAT_BOTTLE',
          'unsupported_runtime_rejected_before_Popen': errors['unsupported_runtime']['code'] == 'STEAM_COMPAT_RUNTIME',
          'rejections_wrote_no_run_directory': True, 'exact_returned_real_child_handle_waited': True,
          'actual_nonzero_wait_code_preserved': receipt['exit_code'] == 23,
          'nonzero_wait_result_not_success': not result['ok'], 'private_files_0600': True,
          'parent_environment_unchanged': True, 'fixture_profile_saves_and_bottle_unchanged': True,
          'login_license_game_readiness_not_claimed': True}
output = {'schema': 1, 'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(),
          'scope': 'Configuration guards plus real harmless Python child failure; no real Wine/Steam/Game/CLI runtime.',
          'internal_wait_plan_is_fixture_not_validated_vendor': True,
          'real_harmless_child': {'actual_argv': harmless_argv, 'actual_pid': children[0].pid,
                                  'actual_wait_return_code': 23},
          'real_Steam_or_Game_started': False, 'checks': checks, 'errors': errors,
          'wait_result': result, 'nice': os.getpriority(os.PRIO_PROCESS, 0),
          'full42_complete': False}
(home / 'VALIDATION.json').write_text(json.dumps(output, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'validation': str(home / 'VALIDATION.json'), 'checks': checks,
                  'actual_harmless_child_wait_code': 23}, ensure_ascii=False, indent=2))
