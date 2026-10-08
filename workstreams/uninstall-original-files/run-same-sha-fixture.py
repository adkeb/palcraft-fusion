"""One original implementation fixture: equal bytes do not imply prior ownership."""
import hashlib
import json
import os
import sys
from pathlib import Path

home = Path(__file__).resolve().parent
sys.path.insert(0, str(home / 'source-v2'))
from installer import core

directory = home / 'fixtures' / 'final-v2-same-sha'
directory.mkdir(parents=True, exist_ok=False)
root = directory / '中文 玩家 root'
root.mkdir()
bottle = directory / 'original-bottle'
bottle.mkdir()
release = directory / 'release-fixture'
release.mkdir()
unmanaged = core.BIN + 'ue4ss/UE4SS-settings.ini'
base_same = core.BIN + 'fixture-owned-copy-same.ini'
base_changed = core.BIN + 'fixture-owned-copy-changed.ini'
save = core.USER + '/Saved/SaveGames/fixture-only.sav'
client_save = core.CLIENT + '/Pal/Saved/SaveGames/fixture-only.sav'
initial = {unmanaged: b'[FixtureOriginalSameSHA]\nEnableHotReload=false\n',
           base_same: b'FIXTURE OWNED COPY; SAME CONTENT\n',
           base_changed: b'FIXTURE OWNED COPY; ORIGINAL CONTENT\n',
           save: b'FIXTURE USER SAVE; NOT REAL GAME DATA\n',
           client_save: b'FIXTURE CLIENT SAVE; NOT REAL GAME DATA\n'}
for rel, raw in initial.items():
    path = root / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(raw)
sentinel = bottle / 'original-settings.txt'
sentinel.write_bytes(b'FIXTURE EXTERNAL BOTTLE; KEEP EXACT CONTENT\n')


def snapshot():
    result = {}
    for rel, path in [(rel, root / rel) for rel in initial] + [('EXTERNAL_FIXTURE_BOTTLE', sentinel)]:
        if path.is_file():
            raw = path.read_bytes()
            result[rel] = {'exists': True, 'sha256': hashlib.sha256(raw).hexdigest(),
                           'bytes': len(raw), 'content_utf8': raw.decode()}
        else:
            result[rel] = {'exists': False}
    return result


before = snapshot()
base_files = {}
for rel in (base_same, base_changed):
    st = (root / rel).stat()
    base_files[rel] = {'bytes': st.st_size, 'mtime_ns': st.st_mtime_ns}
profile = {'schema': 1, 'platform': 'crossover', 'root': str(root),
           'bottle_root': str(bottle), 'bottle_name': bottle.name}
state = {'schema': 1, 'installed': True, 'current': 'fixture-original', 'history': [],
         'files': {}, 'base_files': base_files, 'profile': profile}
core.atomic_json(root / '.palcraft/owner.json', {'schema': 1,
    'kind': 'palcraft-player-owned-root', 'root': str(root), 'id': 'fixture-only'})
core.atomic_json(root / '.palcraft/state.json', state)
payload = {unmanaged: initial[unmanaged], base_same: initial[base_same],
           base_changed: b'FIXTURE OWNED COPY; MANAGED NEW CONTENT\n'}
entries = []
for rel, raw in payload.items():
    path = release / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(raw)
    entries.append({'target': rel, 'sha256': hashlib.sha256(raw).hexdigest(), 'bytes': len(raw)})
core._apply(root, release, {**state, 'current': 'fixture-managed', 'manifest': {'files': entries}})
installed = snapshot()
managed_state = core.get_state(root)
result = core.uninstall(root)
after = snapshot()
checks = {'unmanaged_original_equal_to_payload_before_apply': initial[unmanaged] == payload[unmanaged],
          'unmanaged_original_same_SHA_preserved': after[unmanaged] == before[unmanaged],
          'same_SHA_owned_base_removed': not after[base_same]['exists'],
          'changed_SHA_owned_base_removed': not after[base_changed]['exists'],
          'original_metadata_contains_only_unmanaged_file': set(managed_state['original_files']) == {unmanaged},
          'user_save_unchanged': after[save] == before[save],
          'client_save_unchanged': after[client_save] == before[client_save],
          'external_bottle_unchanged': after['EXTERNAL_FIXTURE_BOTTLE'] == before['EXTERNAL_FIXTURE_BOTTLE']}
assert result['ok'] and all(checks.values())
receipt = {'schema': 1, 'source_module': str(Path(core.__file__)),
           'source_sha256': hashlib.sha256(Path(core.__file__).read_bytes()).hexdigest(),
           'root': str(root), 'nice': os.getpriority(os.PRIO_PROCESS, 0),
           'operation': 'Unmodified core._apply and core.uninstall implementations from proposed v2 source',
           'scope': 'Only 3 synthetic component files, 2 save sentinels and external bottle sentinel; no fake legal-game install or runtime proof.',
           'before': before, 'installed': installed, 'managed_original_files': managed_state['original_files'],
           'managed_base_files': base_files, 'after': after, 'uninstall_result': result,
           'checks': checks, 'full42_complete': False, 'D03_full_case_accepted': False}
output = home / 'final-v2-same-sha-receipt.json'
output.write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({'receipt': str(output), 'uninstall_result': result, 'checks': checks}, ensure_ascii=False, indent=2))
