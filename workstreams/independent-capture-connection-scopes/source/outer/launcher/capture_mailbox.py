"""Authenticated complete visual poses, latest only within the exact capture scope.

The caller has already used HostSession.receive. This never changes world rows,
world sequence, input, collision, snapshots, travel, or acknowledgements.
"""
import base64
import hashlib
import json
import math
import os
import time
from installer.core import atomic_json, owned_path

KEYS = ('mc_uuid', 'world_session', 'dim', 'view', 'mapping', 'mc_epoch',
        'pal_uid', 'session_id', 'generation')
MAX_BYTES = 8 * 1024 * 1024
HOST_KEYS = ('v', 'world_id', 'pal_uid', 'mc_uuid', 'mc_name', 'server_session_id',
             'session_id', 'generation', 'expires_at', 'legacy')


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
    def __init__(self, bridge, lease, identity, native_scope, world_view, clock=time.time):
        self.bridge, self.lease, self.identity = bridge, lease, identity
        self.native_scope, self.world_view, self.clock = native_scope, world_view, clock
        self.binding = None
        self.records, self.parts = {}, {}
        self.serial = 0

    def _current(self):
        # Both getters read the current NativeBootstrap, which only consumes
        # messages already accepted by this HOST lease. Native is a separate
        # authenticated MC connection; its SID/generation must stay independent.
        native, view = self.native_scope(), self.world_view()
        expiry = native.get('expires_at') if isinstance(native, dict) else None
        if (not isinstance(native, dict) or native.get('v') != 2 or native.get('legacy') is not False
                or any(native.get(k) != v for k, v in self.identity.items())
                or native.get('server_session_id') != self.lease.session['server_session_id']
                or type(expiry) not in (int, float) or not math.isfinite(expiry) or expiry <= self.clock()):
            raise ValueError('PROXY_CAPTURE_NATIVE_BINDING')
        if view is not None and (not isinstance(view, dict) or view.get('player') != self.identity['mc_uuid']
                                 or type(view.get('waiting_ack')) is not bool):
            raise ValueError('PROXY_CAPTURE_WORLD_VIEW')
        return native, view

    def _ready(self, row, key, view):
        # Normal resource/travel hold resets Lua's visual cache without sending
        # an unbind to MC. Its already authenticated, same-player old read-only
        # visuals are consumed without publishing a pose or closing the HOST.
        return (view is not None and view['waiting_ack'] is False and key == self.binding
                and all(row.get(k) == view.get(k) for k in ('world_session', 'dim', 'view'))
                and (view.get('mapping') is None or row.get('mapping') == view['mapping']))

    def _stale_visuals(self):
        self.records.clear()
        self._index(True)

    def bind(self, row):
        """Record only the genuine native entity_visual_view accepted for forwarding."""
        key = scope(row)
        native, view = self._current()
        if (row.get('t') != 'entity_visual_view' or row.get('op') not in ('bind', 'unbind')
                or any(row.get(k) != native.get(k) for k in ('mc_uuid', 'pal_uid', 'session_id', 'generation', 'mc_epoch'))):
            raise ValueError('PROXY_CAPTURE_BINDING')
        if (view is None or view['waiting_ack'] is True
                or any(row.get(k) != view.get(k) for k in ('world_session', 'dim', 'view'))
                or view.get('mapping') is not None and row.get('mapping') != view['mapping']):
            self._stale_visuals()
            return False
        value = key if row['op'] == 'bind' else None
        if self.binding != value:
            self.binding = value
            self.records.clear()
            self.parts.clear()
            self._index(True)
        return True

    def _checked(self, row):
        key = scope(row)
        native, view = self._current()
        host = row.get('host_session')
        if (row.get('source') != 'minecraft:entity_renderer_capture_v1' or row.get('read_only') is not True
                or row.get('mc_uuid') != self.identity['mc_uuid'] or row.get('pal_uid') != self.identity['pal_uid']
                or not isinstance(host, dict) or any(host.get(k) != self.lease.session.get(k) for k in HOST_KEYS)
                or any(row.get(k) != native.get(k) for k in ('session_id', 'generation', 'mc_epoch'))
                or not isinstance(row.get('producer'), str) or not row['producer']
                or type(row.get('epoch')) is not int or type(row.get('seq')) is not int):
            raise ValueError('PROXY_CAPTURE_AUTHORITY')
        return key

    def receive(self, row):
        if row.get('t') not in ('entity_visual_cache', 'entity_visual_cache_chunk'):
            return False  # Immutable texture assets retain their original ordered path.
        key = self._checked(row)
        _, view = self._current()
        current_visual = self._ready(row, key, view)
        if not current_visual:
            self._stale_visuals()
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
            # Java serializes the inner cache before HostLink adds the outer
            # envelope. Reuse only this already authenticated chunk's HOST.
            if isinstance(complete, dict):
                complete['host_session'] = row['host_session']
            if (complete.get('t') != 'entity_visual_cache' or self._checked(complete) != key
                    or complete.get('producer') != row['producer'] or complete.get('epoch') != row['epoch']):
                raise ValueError('PROXY_CAPTURE_CHUNK_SCOPE')
            row = complete
        if row.get('complete') is not True or not isinstance(row.get('rows'), list):
            raise ValueError('PROXY_CAPTURE_INCOMPLETE')
        if not current_visual:
            return True  # Consumed stale visual only; no pose/world/ACK publication.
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
        self.binding = None
        self.parts.clear()
        self.records.clear()
        self._index(True)
