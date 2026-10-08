"""Exercise the original transactional writer and uninstaller on synthetic owned files.

This does not create a legal game installation or bypass Bundle/game validation.
Only the supplied local module copy and this script's private fixture are touched.
"""
import argparse
import copy
import hashlib
import importlib.util
import json
import os
import sys
from pathlib import Path


parser = argparse.ArgumentParser()
parser.add_argument('--source', required=True)
parser.add_argument('--name', required=True)
parser.add_argument('--two-transactions', action='store_true')
parser.add_argument('--damage-backup', action='store_true')
parser.add_argument('--writer-source')
parser.add_argument('--retire-settings', action='store_true')
args = parser.parse_args()
home = Path(__file__).resolve().parent
source = Path(args.source).resolve()
sys.path.insert(0, str(source))
from installer import core
writer = core
if args.writer_source:
    spec = importlib.util.spec_from_file_location('original_fixture_writer',
        Path(args.writer_source).resolve() / 'installer/core.py')
    writer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(writer)

directory = home / 'fixtures' / args.name
directory.mkdir(parents=True, exist_ok=False)
root = directory / '中文 玩家 root'
root.mkdir()
bottle = directory / 'original-bottle'
bottle.mkdir()
release = directory / 'release-fixture'
release.mkdir()

settings = core.BIN + 'ue4ss/UE4SS-settings.ini'
component = core.BIN + 'PalCraftOwnedFixture.dll'
modified = core.BIN + 'PalCraftModifiedFixture.dll'
base_file = core.CLIENT + '/Engine/fixture-owned-base.dat'
unowned = core.CLIENT + '/player-notes.txt'
personal_save = core.USER + '/Saved/SaveGames/fixture-only.sav'
client_save = core.CLIENT + '/Pal/Saved/SaveGames/fixture-only.sav'
original = {
    settings: b'[FixtureOriginalSettings]\nEnableHotReload=true\n',
    base_file: b'FIXTURE OWNED BASE; NOT A GAME EXECUTABLE\n',
    unowned: b'FIXTURE UNOWNED PLAYER NOTES\n',
    personal_save: b'FIXTURE PERSONAL SAVE; NOT REAL GAME DATA\n',
    client_save: b'FIXTURE CLIENT SAVE; NOT REAL GAME DATA\n',
}
for rel, data in original.items():
    path = root / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
sentinel = bottle / 'original-settings.txt'
sentinel.write_bytes(b'FIXTURE ORIGINAL BOTTLE; KEEP EXACT CONTENT\n')
st = (root / base_file).stat()
profile = {'schema': 1, 'platform': 'crossover', 'root': str(root),
           'bottle_root': str(bottle), 'bottle_name': bottle.name}
state = {'schema': 1, 'installed': True, 'current': 'fixture-original',
         'history': [], 'files': {}, 'profile': profile,
         'base_files': {base_file: {'bytes': st.st_size, 'mtime_ns': st.st_mtime_ns}}}
core.atomic_json(root / '.palcraft/owner.json', {'schema': 1,
    'kind': 'palcraft-player-owned-root', 'root': str(root), 'id': 'fixture-only'})
core.atomic_json(root / '.palcraft/state.json', state)


def snapshot():
    result = {}
    for rel in (*original, component, modified):
        path = root / rel
        if path.is_file():
            raw = path.read_bytes()
            result[rel] = {'exists': True, 'sha256': hashlib.sha256(raw).hexdigest(),
                           'bytes': len(raw), 'content_utf8': raw.decode()}
        else:
            result[rel] = {'exists': False}
    raw = sentinel.read_bytes()
    result['EXTERNAL_FIXTURE_BOTTLE'] = {'exists': True,
        'sha256': hashlib.sha256(raw).hexdigest(), 'bytes': len(raw),
        'content_utf8': raw.decode()}
    return result


before = snapshot()
payload = {settings: b'[FixtureManagedSettings]\nEnableHotReload=false\n',
           component: b'FIXTURE OWNED COMPONENT\n', modified: b'FIXTURE MANAGED BEFORE USER EDIT\n'}
entries = []
for rel, data in payload.items():
    path = release / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    entries.append({'target': rel, 'sha256': hashlib.sha256(data).hexdigest(), 'bytes': len(data)})
after_state = {**copy.deepcopy(state), 'current': 'fixture-managed-v1',
               'manifest': {'files': entries}, 'history': ['fixture-original']}
writer._apply(root, release, after_state)
if args.two_transactions:
    data = b'[FixtureManagedSettingsV2]\nEnableHotReload=false\n'
    (release / settings).write_bytes(data)
    entries[0]['sha256'] = hashlib.sha256(data).hexdigest()
    entries[0]['bytes'] = len(data)
    after_state = copy.deepcopy(core.get_state(root))
    after_state.update(current='fixture-managed-v2',
                       manifest={'files': entries[1:] if args.retire_settings else entries})
    writer._apply(root, release, after_state)
(root / modified).write_bytes(b'FIXTURE USER MODIFIED; KEEP EXACT CONTENT\n')
installed = snapshot()
journals = []
for path in (root / '.palcraft/transactions').glob('*/journal.json'):
    value = core.read_json(path)
    journals.append({'id': value['id'], 'phase': value['phase'], 'changes': value['changes']})
if args.damage_backup:
    for path in (root / '.palcraft/transactions').glob('*/journal.json'):
        value = core.read_json(path)
        for item in value['changes']:
            if item['target'] == settings and item['old_sha256'] == before[settings]['sha256']:
                (path.parent / 'before' / settings).write_bytes(b'FIXTURE DAMAGED BACKUP\n')
try:
    result = core.uninstall(root)
except core.PlayerError as error:
    result = error.as_dict()
after = snapshot()
checks = {
    'owned_component_removed': not after[component]['exists'],
    'owned_base_removed': not after[base_file]['exists'],
    'original_settings_restored': after[settings] == before[settings],
    'personal_save_unchanged': after[personal_save] == before[personal_save],
    'client_save_unchanged': after[client_save] == before[client_save],
    'unowned_file_unchanged': after[unowned] == before[unowned],
    'user_modified_component_unchanged': after[modified] == installed[modified],
    'external_fixture_bottle_unchanged': after['EXTERNAL_FIXTURE_BOTTLE'] == before['EXTERNAL_FIXTURE_BOTTLE'],
    'backup_error_caused_no_payload_deletion': result.get('ok') is False and after == installed,
}
receipt = {'schema': 1, 'source_module': str(Path(core.__file__)),
           'source_sha256': hashlib.sha256(Path(core.__file__).read_bytes()).hexdigest(),
           'writer_source_module': str(Path(writer.__file__)),
           'writer_source_sha256': hashlib.sha256(Path(writer.__file__).read_bytes()).hexdigest(),
           'root': str(root), 'nice': os.getpriority(os.PRIO_PROCESS, 0),
           'operation': 'Original core._apply then original core.uninstall',
           'scope': 'Synthetic owned-root file behavior only; no CLI install/legal game data/startup/real Saved, profile or Steam access.',
           'two_transactions': args.two_transactions, 'damaged_backup': args.damage_backup,
           'settings_retired_by_second_transaction': args.retire_settings,
           'before': before, 'installed': installed, 'after': after,
           'transaction_journals': journals, 'uninstall_result': result, 'checks': checks,
           'full42_complete': False, 'D03_full_case_accepted': False}
output = home / (args.name + '-receipt.json')
output.write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'receipt': str(output), 'uninstall_result': result, 'checks': checks}, ensure_ascii=False, indent=2))
