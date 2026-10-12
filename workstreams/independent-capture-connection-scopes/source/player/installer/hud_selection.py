"""Exact existing v5-idle HUD selection, with one role and original target name."""
import copy
import hashlib

HUD_TARGET = 'PalCraft-Dev/player-tools/bin/hud-overlay-v4'
HUD_SHA256 = '1eff9ccfba59fc525cb94b85443725643c9362c75a6576f59ebf5e313ec631d1'
HUD_BYTES = 296240
HUD_SOURCE_SHA256 = 'fb6f6fe75de8d7e5d1fb879cbc9df211aab001bfafb9cca5ac92259910265950'


def select_v5_idle(manifest, data):
    if len(data) != HUD_BYTES or hashlib.sha256(data).hexdigest() != HUD_SHA256:
        raise ValueError('Use the exact existing v5-idle artifact; do not rebuild or substitute it')
    updated = copy.deepcopy(manifest)
    roles = [entry for entry in updated['files'] if entry.get('role') == 'mac_hud']
    if len(roles) != 1 or roles[0]['target'] != HUD_TARGET:
        raise ValueError('HUD role must be unique and retain its approved original target')
    roles[0].update(sha256=HUD_SHA256, bytes=HUD_BYTES, executable=True,
                   implementation_version='5-idle', source_sha256=HUD_SOURCE_SHA256)
    updated['version'] = '0.4.0-mac-offline-standalone-candidate.2-hud5-idle'
    updated['requirements']['mac_hud'] = {'version': '5-idle', 'sha256': HUD_SHA256,
        'bytes': HUD_BYTES, 'source_sha256': HUD_SOURCE_SHA256,
        'relay_sha256': '685ad3caaef9c9e9792bae77e18a5b3ed3f16ca51d409f3a68a696ab5b700191',
        'port': 25603, 'night_hud_fps': 10, 'source_age_limit_ms': 250, 'titlebar_height': 28,
        'wire': 'MCPT/PHUD2/HCLK unchanged', 'physical_HUD_verified': False}
    return updated
