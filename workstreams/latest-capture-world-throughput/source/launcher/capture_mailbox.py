"""Authenticated complete visual poses, latest only within the exact capture scope.

The caller has already used HostSession.receive. This never changes world rows,
world sequence, input, collision, snapshots, travel, or acknowledgements.
"""
import base64
import hashlib
import json
import os
from installer.core import atomic_json, owned_path

KEYS = ('mc_uuid', 'world_session', 'dim', 'view', 'mapping', 'mc_epoch',
        'pal_uid', 'session_id', 'generation')
MAX_BYTES = 8 * 1024 * 1024


def scope(row):
    values = tuple(row.get(key) for key in KEYS)
    for key, value in zip(KEYS, values):
        if key in ('view', 'generation'):
            if type(value) is not int or value < (1 if key == 'generation' else 0):
                raise ValueError('PROXY_CAPTURE_SCOPE')
        elif not isinstance(value, str) or not value or len(value) > 256:
            raise ValueError('PROXY_CAPTURE_SCOPE')
    return values


class CaptureMailbox:
    def __init__(self, bridge, lease, identity):
        self.bridge, self.lease, self.identity = bridge, lease, identity
        self.records, self.parts = {}, {}
        self.serial = 0

    def _checked(self, row):
        key = scope(row)
        if (row.get('source') != 'minecraft:entity_renderer_capture_v1' or row.get('read_only') is not True
                or row.get('mc_uuid') != self.identity['mc_uuid'] or row.get('pal_uid') != self.identity['pal_uid']
                or row.get('session_id') != self.lease.session['session_id']
                or row.get('generation') != self.lease.session['generation']
                or not isinstance(row.get('producer'), str) or not row['producer']
                or type(row.get('epoch')) is not int or type(row.get('seq')) is not int):
            raise ValueError('PROXY_CAPTURE_AUTHORITY')
        return key

    def receive(self, row):
        if row.get('t') not in ('entity_visual_cache', 'entity_visual_cache_chunk'):
            return False  # Immutable texture assets retain their original ordered path.
        key = self._checked(row)
        identity = hashlib.sha256(json.dumps(key, separators=(',', ':')).encode()).hexdigest()
        if identity not in self.records and len(self.records) >= 16:
            return False
        if row['t'] == 'entity_visual_cache_chunk':
            digest, size, count, index = (row.get(k) for k in ('sha256', 'bytes', 'chunks', 'index'))
            if (not isinstance(digest, str) or len(digest) != 64 or any(c not in '0123456789abcdef' for c in digest)
                    or type(size) is not int or not 0 < size <= MAX_BYTES
                    or type(count) is not int or not 1 <= count <= 171
                    or type(index) is not int or not 0 <= index < count or not isinstance(row.get('base64'), str)):
                raise ValueError('PROXY_CAPTURE_CHUNK')
            old = self.parts.get(key)
            header = (digest, size, count, row['producer'], row['epoch'])
            if old is None or old['header'] != header:
                if len(self.parts) >= 16 and key not in self.parts:
                    return False  # Keep the existing full-data journal fallback at the cap.
                old = {'header': header, 'parts': {}, 'bytes': 0}
                self.parts[key] = old
            part = base64.b64decode(row['base64'], validate=True)
            prior = old['parts'].get(index)
            if prior is not None and prior != part:
                raise ValueError('PROXY_CAPTURE_CHUNK_CONFLICT')
            if prior is None:
                old['parts'][index] = part
                old['bytes'] += len(part)
            if old['bytes'] > size:
                raise ValueError('PROXY_CAPTURE_CHUNK_SIZE')
            if len(old['parts']) != count:
                return True  # Private assembly only; never a world/capture ACK.
            raw = b''.join(old['parts'][i] for i in range(count))
            del self.parts[key]
            if len(raw) != size or hashlib.sha256(raw).hexdigest() != digest:
                raise ValueError('PROXY_CAPTURE_CHUNK_HASH')
            complete = json.loads(raw)
            if (complete.get('t') != 'entity_visual_cache' or self._checked(complete) != key
                    or complete.get('producer') != row['producer'] or complete.get('epoch') != row['epoch']):
                raise ValueError('PROXY_CAPTURE_CHUNK_SCOPE')
            complete['host_session'] = row['host_session']
            row = complete
        if row.get('complete') is not True or not isinstance(row.get('rows'), list):
            raise ValueError('PROXY_CAPTURE_INCOMPLETE')
        old = self.records.get(identity)
        if old and old['producer'] == row['producer'] and (row['epoch'], row['seq']) <= (old['epoch'], old['seq']):
            return True  # Exact-scope superseded complete pose; world stream is untouched.
        if old is None and len(self.records) >= 16:
            return False
        raw = json.dumps(row, ensure_ascii=False, separators=(',', ':')).encode()
        if len(raw) > MAX_BYTES:
            raise ValueError('PROXY_CAPTURE_TOO_LARGE')
        self.serial += 1
        payload = 'entity-capture-stream/' + identity + '.json'
        # The whole original cache is saved before its small index publication.
        # A reader checks actual scope/producer/epoch/seq against this index.
        target = owned_path(self.bridge, payload)
        target.parent.mkdir(parents=True, exist_ok=True)
        temporary = target.with_name(target.name + '.tmp')
        with temporary.open('wb') as out:
            out.write(raw + b'\n')
            out.flush()
        os.replace(temporary, target)
        record = {key: row[key] for key in KEYS}
        record.update(serial=self.serial, producer=row['producer'], epoch=row['epoch'], seq=row['seq'],
                      bytes=len(raw), payload=payload)
        self.records[identity] = record
        self._index(False)
        return True

    def _index(self, stale):
        atomic_json(owned_path(self.bridge, 'entity-capture-stream/index.json'),
                    {'schema': 1, 'stale': stale, 'host_session_id': self.lease.session['session_id'],
                     'generation': self.lease.session['generation'],
                     'records': [] if stale else list(self.records.values())})

    def stop(self):
        self.parts.clear()
        self.records.clear()
        self._index(True)
