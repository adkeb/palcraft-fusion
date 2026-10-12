#!/usr/bin/env python3
"""Enroll only a really paid, complete empty ordinary box from live setup WAL + installed Level.

No grants, removals, world edits, RPCs or service calls. Writes the missing config
only after actual build/cost/ownership/geometry/save checks; never fabricates a witness.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import uuid
from escrow_bootstrap import lab_config, normalized
from escrow_io import read_and_force
from escrow_witness import decode_save, ZERO
from exchange_recovery import atomic_write


def read_record(path):
    return json.loads(read_and_force(path, 4 * 1024 * 1024))


def _latest_durable(root, prefix):
    rows = sorted(p for p in root.glob(prefix + '.r*.json')
                  if re.fullmatch(re.escape(prefix) + r'\.r\d{6}\.json', p.name))
    last = None
    for revision, path in enumerate(rows, 1):
        row = read_record(path)
        if row.get('revision') != revision or read_record(path.with_name(path.name[:-5] + '.durable.json')) != row:
            raise ValueError('Incomplete/uncertain durable exchange history prevents enrollment replacement')
        last = row
    return last


def read_terminal_refund(root, tx):
    """Enrollment only: MC may retire Tags after forcing this terminal journal.

    The original atomic-save receipts prove the completed debit/refund; the
    current NBT proves the same world/player. Absence is reported as absence,
    never as a newly observed retirement record or a permit for another leg.
    """
    import gzip, io, struct
    import escrow_credit
    txid = str(uuid.UUID(tx['id']))
    journal = root / ('mc-' + txid + '.json')
    terminal_data = read_and_force(journal, 4 * 1024 * 1024)
    if (txid != tx['id'] or json.loads(terminal_data) != tx or type(tx.get('protocol')) is not int
            or tx['protocol'] != 3 or tx.get('state') != 'refunded' or tx.get('mc_leg') != 'refund'
            or tx.get('to_mc') is not False or tx.get('action') != 'credit'):
        raise ValueError('Original forced MC terminal refund differs')
    player_data = None
    for leg in ('debit', 'refund'):
        receipt = tx.get('mc_' + leg + '_receipt', {})
        marker = f'palcraft.exchange.v3:{txid}:{leg}'
        if (tx.get('mc_' + leg + '_durable') is not True or receipt.get('leg') != leg
                or receipt.get('marker') != marker
                or any(receipt.get(k) != tx.get(k) for k in ('protocol', 'id', 'fingerprint', 'mc_uid', 'mc_world'))
                or not re.fullmatch(r'[0-9a-f]{64}', receipt.get('saved_player_sha256', ''))):
            raise ValueError('Original atomic MC debit/refund receipt is incomplete')
        path = escrow_credit.player_file(receipt['player_data'], tx)
        if player_data is not None and player_data != path:
            raise ValueError('Original MC debit/refund saved players differ')
        player_data = path
    before = player_data.stat()
    data = read_and_force(player_data, 16 * 1024 * 1024)
    raw = data
    if raw[:2] == b'\x1f\x8b':
        with gzip.GzipFile(fileobj=io.BytesIO(raw)) as zipped:
            raw = zipped.read(16 * 1024 * 1024 + 1)
    saved = escrow_credit.NbtReader(raw).root()
    encoded = saved.get('UUID')
    if not isinstance(encoded, list) or len(encoded) != 4 or any(type(x) is not int for x in encoded):
        raise ValueError('Current saved MC UUID missing')
    actual_uid = str(uuid.UUID(bytes=struct.pack('>4I', *(x & 0xffffffff for x in encoded))))
    tags = saved.get('Tags', [])
    if (actual_uid != tx['mc_uid'] or player_data.name != actual_uid + '.dat'
            or not isinstance(tags, list) or any(type(x) is not str for x in tags)):
        raise ValueError('Current saved MC terminal player identity differs')
    after = player_data.stat()
    if ((before.st_mtime_ns, before.st_size, before.st_ino) != (after.st_mtime_ns, after.st_size, after.st_ino)
            or player_data.read_bytes() != data or journal.read_bytes() != terminal_data):
        raise ValueError('Original MC terminal journal/player changed during verification')
    marker = tx['mc_refund_receipt']['marker']
    return {'proof_kind': 'forced_terminal_refund_and_current_saved_player',
            'terminal_record': str(journal.resolve()),
            'terminal_record_sha256': hashlib.sha256(terminal_data).hexdigest(),
            'original_refund_receipt': tx['mc_refund_receipt'],
            'original_debit_receipt': tx['mc_debit_receipt'],
            'current_player_sha256': hashlib.sha256(data).hexdigest(),
            'player_data': str(player_data), 'saved_player_uid': actual_uid,
            'expected_refund_marker': marker, 'current_refund_marker_present': marker in tags}


def missing_enrollment(root, output, saved, data, level, scope, setup_id):
    import escrow_standalone
    if not scope:
        raise ValueError('Missing-box replacement is limited to the actual standalone world')
    original = read_and_force(output)
    old = json.loads(original)
    if (old.get('protocol') != 3 or old.get('runtime_scope') != escrow_standalone.lua_scope(scope)
            or Path(old.get('level_path', '')).resolve() != level.resolve()):
        raise ValueError('Previous enrollment belongs to another actual runtime world')
    c = old['candidate']
    if c.get('owner_uid') != scope['pal_uid'] or old['enrollment']['setup_id'] == setup_id:
        raise ValueError('Keep the original paid setup; replacement requires another normally paid build')
    if c['model_id'] in saved['models'] or c['container_id'] in saved['containers']:
        raise ValueError('Original saved model/container still exists; restore its normal binding instead')
    current = root / 'escrow-leases-current.json'
    if current.exists():
        index = read_record(current)
        if index.get('protocol') != 3 or not isinstance(index.get('leases'), dict):
            raise ValueError('Actual durable lease index unavailable')
        for cid, lease in index['leases'].items():
            if lease.get('container_id') != cid or lease.get('status') != 'released':
                raise ValueError('An original native reservation prevents replacing enrollment')
            if _latest_durable(root, 'escrow-' + cid) != lease:
                raise ValueError('Lease CURRENT differs from its original durable WAL')
    active = _latest_durable(root, 'pal-active')
    terminal_mc_proof = None
    if active:
        if active.get('event') != 'end':
            raise ValueError('Recover/refund the original active transaction before replacing enrollment')
        mc = read_record(root / ('mc-' + str(uuid.UUID(active['id'])) + '.json'))
        if mc.get('id') != active['id'] or mc.get('state') not in {'completed', 'rejected', 'refunded'}:
            raise ValueError('Original MC transaction has not completed its durable cleanup/refund')
        pal = _latest_durable(root, 'pal-' + active['id'])
        if not pal or any(pal.get(k) != mc.get(k) for k in ('protocol', 'id', 'mc_uid', 'player_uid', 'mc_world', 'item', 'count', 'action', 'fingerprint')):
            raise ValueError('Original terminal Pal/MC identity differs')
        if mc['state'] in {'refunded', 'rejected'}:
            if pal.get('status') != 'rejected' or pal.get('lease') is not None or pal.get('effect_attempted') is not False:
                raise ValueError('Original native no-effect rejection is not durable')
        if mc['state'] == 'refunded':
            receipt = mc.get('mc_refund_receipt', {})
            if (mc.get('mc_refund_durable') is not True or receipt.get('leg') != 'refund'
                    or any(receipt.get(k) != mc.get(k) for k in ('protocol', 'id', 'fingerprint', 'mc_uid', 'mc_world'))):
                raise ValueError('Original MC refund is not yet saved')
            terminal_mc_proof = read_terminal_refund(root, mc)
        elif mc['state'] == 'completed':
            if (pal.get('released') is not True or pal.get('durable') is not True
                    or pal.get('escrow_empty_durable') is not True or mc.get('escrow_empty_durable') is not True):
                raise ValueError('Original ordinary exchange has not durably released its escrow')
    digest = hashlib.sha256(original).hexdigest()
    archive = root / ('escrow-config-before-replacement-' + digest + '.json')
    if archive.exists():
        if read_and_force(archive) != original:
            raise ValueError('Original enrollment archive differs')
    else:
        from escrow_bootstrap import immutable_bytes
        immutable_bytes(archive, original)
    return original, {'model_id': c['model_id'], 'container_id': c['container_id'],
                      'enrollment_save_sha256': c.get('enrollment_save_sha256'),
                      'original_config_sha256': digest, 'original_config_archive': str(archive),
                      'actual_missing_saved_Level_sha256': hashlib.sha256(data).hexdigest(),
                      'original_model_and_container_absent': True,
                      'previous_active_end_revision': active.get('revision') if active else None,
                      'actual_original_MC_refund_proof': terminal_mc_proof}


def enroll(root, server_root, level, setup_id, durable_dll, credit_dll, vendor=None, lab_candidate=False, standalone_scope=None, replace_missing=False):
    scope = None
    if standalone_scope:
        import escrow_standalone
        scope = escrow_standalone.load_scope(standalone_scope)
        escrow_standalone.validate_level(scope, level)
        if Path(root).resolve() != Path(scope['exchange_root_host']):
            raise ValueError('Actual standalone exchange root differs')
    else:
        lab_config(server_root, level)
    root, level = Path(root), Path(level)
    setup_id = str(uuid.UUID(setup_id))
    prefix = f'escrow-setup-{setup_id}'
    rows = sorted(path for path in root.glob(prefix + '.r*.json') if re.fullmatch(re.escape(prefix) + r'\.r\d{6}\.json', path.name))
    if not rows:
        raise ValueError('Actual paid setup WAL is missing; do not invent paid evidence')
    op = None
    for revision, path in enumerate(rows, 1):
        row = read_record(path)
        if row.get('revision') != revision or row.get('id') != setup_id or row.get('kind') != 'normal_paid_escrow_setup':
            raise ValueError('Setup WAL identity/revision differs')
        receipt = path.with_name(path.name[:-5] + '.durable.json')
        if not receipt.exists() or read_record(receipt) != row:
            raise ValueError('Setup revision has no actual matching durable receipt')
        op = row
    if (op.get('status') != 'ready_for_saved_enrollment' or op.get('request_returned') is not True or
            op.get('attempted') is not True or op.get('bNotConsumeMaterials') is not False):
        raise ValueError('Actual normal consuming build has not completed')
    before, after = op['before'], op['after']
    if scope:
        if not all(escrow_standalone.authority_matches(scope, v) for v in (before, after)) or before.get('recipe_work') != 1000:
            raise ValueError('Actual singleplayer host/world/normal work differs from this paid WAL')
        if Path(durable_dll).resolve() != Path(scope['durable_dll_host']) or Path(credit_dll).resolve() != Path(scope['credit_dll_host']):
            raise ValueError('Standalone native files differ from the configured Mac/Wine pair')
    if before.get('recipe') != {'Wood': 15, 'Stone': 5} or before.get('wood', 0) < 15 or before.get('stone', 0) < 5:
        raise ValueError('Actual unlocked recipe/carried resource prerequisite differs')
    if before.get('technology_unlocked') is not True or before.get('player_uid') != after.get('player_uid') or before.get('guild_id') != after.get('guild_id'):
        raise ValueError('Real owner/guild/technology differs')
    carried = {'Wood': after['wood'] - before['wood'], 'Stone': after['stone'] - before['stone']}
    immediate = op.get('native_after', {}).get('world_totals', {})
    world_before = before.get('world_totals', {})
    world = {key: immediate.get(key, 0) - world_before.get(key, 0) for key in ('Wood', 'Stone')}
    if carried != {'Wood': -15, 'Stone': -5} and world != {'Wood': -15, 'Stone': -5}:
        raise ValueError('Observed real resource delta is not -15 Wood/-5 Stone')
    c = op['candidate']
    if c['model_id'] in {x['model_id'] for x in before['chests']} or c.get('build_player_uid') != before['player_uid']:
        raise ValueError('This is not the actual newly built paid owner box')
    if c.get('guild_id') not in (ZERO, before['guild_id']):
        raise ValueError('Actual paid model belongs to another guild')
    if c.get('guild_id') == ZERO and (c.get('ownership') != 'paid_builder' or
            c.get('owner_uid') != before['player_uid'] or c.get('owner_guild_id') != before['guild_id']):
        raise ValueError('Actual zero-guild paid builder binding is missing')
    target = op['target']['position']
    if sum((c['position'][axis] - target[axis]) ** 2 for axis in ('x', 'y')) > 150 ** 2 or abs(c['position']['z'] - target['z']) > 150:
        raise ValueError('Actual paid model differs from the original build target')
    if c.get('type') != 'ItemChest' or c.get('base_id') != ZERO or not c.get('empty') or not c.get('completed') or c.get('hp', 0) <= 0:
        raise ValueError('Actual empty completed outside-base ordinary box required')
    for base in after['bases']:
        if base.get('ok') is not True or not base.get('position') or type(base.get('range')) not in (int, float):
            raise ValueError('Actual complete base-range census required')
        dx, dy = c['position']['x'] - base['position']['x'], c['position']['y'] - base['position']['y']
        if dx * dx + dy * dy <= (base['range'] + 1000) ** 2:
            raise ValueError('Actual base transport/crafting radius overlaps this box')
    before_stat = level.stat()
    if before_stat.st_mtime_ns < after['observed_unix'] * 1_000_000_000:
        raise ValueError('Installed Level predates completed paid-box observation; wait for normal actual save')
    data = read_and_force(level)
    saved = decode_save(data, vendor)
    model = saved['models'][c['model_id']]
    for key in ('model_id', 'concrete_id', 'container_id', 'base_id', 'guild_id', 'type', 'position', 'build_player_uid'):
        if model.get(key) != c.get(key):
            raise ValueError('Actual installed saved model binding differs: ' + key)
    box = saved['containers'][c['container_id']]
    if model.get('hp', 0) <= 0 or model.get('completed') is not True or box['capacity'] != c['capacity'] or any(v['count'] for v in box['slots'].values()):
        raise ValueError('Actual installed save box is incomplete, rebound, nonempty or destroyed')
    current_stat = level.stat()
    if (before_stat.st_mtime_ns, before_stat.st_size, before_stat.st_ino) != (current_stat.st_mtime_ns, current_stat.st_size, current_stat.st_ino) or level.read_bytes() != data:
        raise ValueError('Actual installed Level changed during paid enrollment verification')
    if read_record(rows[-1]) != op or (root / f'{prefix}.r{op["revision"] + 1:06d}.json').exists():
        raise ValueError('Setup observation advanced during enrollment')
    output = root / 'escrow-config.json'
    original_config, replaces = None, None
    if output.exists():
        if not replace_missing:
            raise ValueError('Existing enrollment requires explicit --replace-missing after original recovery')
        original_config, replaces = missing_enrollment(root, output, saved, data, level, scope, setup_id)
    elif replace_missing:
        raise ValueError('There is no original enrollment to replace')
    current = root / 'escrow-leases-current.json'
    if current.exists() and any(x.get('status') != 'released' for x in read_record(current).get('leases', {}).values()):
        raise ValueError('An in-flight escrow lease exists; do not enroll another box')
    for dll in (durable_dll, credit_dll):
        if not Path(dll).is_file():
            raise ValueError('Actual configured native dependency is not deployed: ' + str(dll))
    candidate = {key: c[key] for key in ('model_id', 'concrete_id', 'container_id', 'base_id', 'guild_id', 'type', 'position', 'capacity', 'source_base_id')}
    candidate.update(build_player_uid=c['build_player_uid'], owner_uid=before['player_uid'],
                     owner_guild_id=before['guild_id'], ownership='paid_builder' if c['guild_id'] == ZERO else 'guild')
    candidate['enrollment_save_sha256'] = hashlib.sha256(data).hexdigest()
    config = {'protocol': 3, 'candidate': candidate, 'durable_dll': scope['durable_dll_windows'] if scope else str(durable_dll), 'credit_dll': scope['credit_dll_windows'] if scope else str(credit_dll),
              'level_path': str(level.resolve()), 'lab_candidate': lab_candidate, 'credit_verified': False,
              'isolation_evidence': {'runtime_verified': False, 'model_id': c['model_id'], 'container_id': c['container_id']},
              'enrollment': {'setup_id': setup_id, 'setup_revision': op['revision'], 'player_uid': before['player_uid'],
                             'cost': {'Wood': 15, 'Stone': 5}, 'carried_delta': carried, 'same_thread_world_delta': world,
                             'installed_level_sha256': candidate['enrollment_save_sha256'], 'ordinary_paid_build_observed': True,
                             'runtime_isolation_verified': False}}
    if scope: config['runtime_scope'] = escrow_standalone.lua_scope(scope)
    if replaces:
        config['replaces'] = replaces
        if read_and_force(output) != original_config:
            raise ValueError('Original enrollment changed during replacement')
    if level.read_bytes() != data:
        raise ValueError('Actual installed Level changed before enrollment publication')
    atomic_write(root / f'escrow-enrollment-{setup_id}.json', config['enrollment'])
    atomic_write(output, config)
    return {'config': str(output), 'model_id': c['model_id'], 'container_id': c['container_id'], 'save_sha256': candidate['enrollment_save_sha256'],
            'paid_cost': {'Wood': 15, 'Stone': 5}, 'runtime_verified': False, 'lab_candidate': lab_candidate,
            'replaces': replaces, 'normal_credit_policy': 'current_owned_standalone' if scope else 'verified_network_policy'}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ('root', 'level', 'durable-dll', 'credit-dll'):
        p.add_argument('--' + key, type=Path, required=True)
    p.add_argument('--server-root', type=Path, help='Required only by the preserved network/Lab branch')
    p.add_argument('--setup-id', required=True);p.add_argument('--parser-vendor', type=Path)
    p.add_argument('--standalone-scope', type=Path, help='Actual configured private Mac singleplayer runtime profile')
    p.add_argument('--lab-candidate', action='store_true', help='Explicit already-authorized BridgeLab pilot; never claims daily runtime verification')
    p.add_argument('--replace-missing', action='store_true', help='Preserve the old enrollment and register another truly paid box only after the old box is absent from actual Saved and the original transaction is terminal')
    a = p.parse_args()
    if not a.standalone_scope and not a.server_root: p.error('--server-root is required for the network/Lab branch')
    print(json.dumps(enroll(a.root, a.server_root, a.level, a.setup_id, a.durable_dll, a.credit_dll, a.parser_vendor, a.lab_candidate, a.standalone_scope, a.replace_missing), ensure_ascii=False))


if __name__ == '__main__':
    main()
