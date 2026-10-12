"""Lossless, row-local snapshot encoding after HostSession.receive.

No I/O, identity creation, native calls, or world/ACK state. The caller opts in
only with the paired Lua reader. Ordinary events keep their original v2 JSON.
"""
import json
import math


ENCODING = 'snapshot_palette_v1'
FIELD_ENCODING = 'snapshot_field_dictionary_v1'
_RESERVED = frozenset(('encoding', 'mode', 'op_count', 'snapshot', 'palette', 'refs'))
_SNAPSHOT_EVENTS = frozenset(('snapshot_begin', 'snapshot_end', 'snapshot_cancel'))
_MAX_OPS = 8192  # The existing World:ingest batch limit, not a new scope limit.
_MAX_SCOPES = 512  # The existing MC snapshot-job limit.
_MAX_WIRE_BYTES = 1048576  # The existing Lua JSON input limit.


def _integer(value):
    return type(value) is int or (type(value) is float and math.isfinite(value) and value.is_integer())


def _coordinates(value, count):
    return (isinstance(value, list) and len(value) == count and
            all(_integer(number) and abs(number) <= 30000000 for number in value))


def _bounds(value):
    return (_coordinates(value, 6) and
            all(value[index] < value[index + 3] for index in range(3)))


def _inside(at, bounds):
    return all(bounds[index] <= at[index] < bounds[index + 3] for index in range(3))


def _dump(value):
    # Exactly the existing proxy's native JSON options, including ASCII escaping.
    return json.dumps(value, separators=(',', ':'))


def _reject():
    # The proxy may report this constant without disclosing a packet or identity.
    raise ValueError('PROXY_SNAPSHOT_TRANSPORT')


class SnapshotEncoder:
    def __init__(self, player):
        if not isinstance(player, str) or not player:
            _reject()
        self.player = player  # The existing authenticated guest's actual UUID.
        self.scopes = {}
        self.session = None

    @staticmethod
    def _full(row):
        result = dict(row)
        result.update(v=3, encoding=ENCODING, mode='full', op_count=len(row['ops']))
        return result

    def _event(self, row, event, key):
        kind = event['op']
        full_json = _dump(self._full(row))
        if kind == 'snapshot_begin':
            if event.get('player') != self.player:
                return _dump(row)
            if len(full_json) > _MAX_WIRE_BYTES:
                # Never register an encoded scope if its BEGIN stayed v2.
                return _dump(row)
            if not _bounds(event.get('bounds')) or not _coordinates(event.get('at'), 2):
                _reject()
            scope = self.scopes.get(key)
            value = (tuple(event['bounds']), tuple(event['at']), event['player'])
            if scope is not None and scope != value:
                _reject()
            if scope is None and len(self.scopes) >= _MAX_SCOPES:
                _reject()
            self.scopes[key] = value
        else:
            scope = self.scopes.get(key)
            if scope is None:
                return _dump(row)
            if not _bounds(event.get('bounds')) or not _coordinates(event.get('at'), 2):
                _reject()
            value = (tuple(event.get('bounds', ())), tuple(event.get('at', ())), event.get('player'))
            if value != scope:
                _reject()
            del self.scopes[key]
        # BEGIN/BODY/END/CANCEL all reject an old v2-only World reducer. Keeping
        # BEGIN/END as v2 could make a rejected body commit as an empty snapshot.
        return full_json if len(full_json) <= _MAX_WIRE_BYTES else _dump(row)

    def encode_json(self, row):
        if not isinstance(row, dict) or row.get('t') != 'blocks' or row.get('v') != 2:
            return _dump(row)
        if (not isinstance(row.get('session'), str) or not row['session'] or
                not isinstance(row.get('dim'), str) or not row['dim'] or
                not _integer(row.get('seq')) or row['seq'] < 1):
            return _dump(row)
        ops, lifecycle = row.get('ops'), row.get('lifecycle', [])
        if not isinstance(ops, list) or not isinstance(lifecycle, list):
            return _dump(row)
        if len(ops) > _MAX_OPS:
            _reject()
        # Reserve only wire keys; unknown fields inside an op remain complete.
        # A v2 source that already owns a wire key is never rewritten.
        if any(key in row for key in _RESERVED):
            return _dump(row)
        session, dimension = row['session'], row['dim']
        if self.session != session:
            self.scopes.clear()  # Match the original World reducer's session reset.
            self.session = session
        for event in lifecycle:
            if isinstance(event, dict) and event.get('op') == 'world_unload':
                self.scopes = {key: scope for key, scope in self.scopes.items()
                               if key[:2] != (session, dimension)}
        if not ops and len(lifecycle) == 1 and isinstance(lifecycle[0], dict):
            event = lifecycle[0]
            if event.get('op') in _SNAPSHOT_EVENTS:
                snapshot = event.get('snapshot')
                if not isinstance(snapshot, str) or not snapshot:
                    _reject()
                return self._event(row, event, (session, dimension, snapshot))
        if not ops or lifecycle:
            return _dump(row)
        first = ops[0]
        if not isinstance(first, dict) or not isinstance(first.get('snapshot'), str) or not first['snapshot']:
            return _dump(row)
        snapshot = first['snapshot']
        scope = self.scopes.get((session, dimension, snapshot))
        if scope is None:
            # A fresh proxy never invents the BEGIN it missed on reconnect.
            return _dump(row)
        palette, references, by_serialized_value = [], [], {}
        for op in ops:
            if (not isinstance(op, dict) or op.get('snapshot') != snapshot or
                    op.get('op') not in ('upsert', 'remove') or
                    not _coordinates(op.get('at'), 3) or not _inside(op['at'], scope[0])):
                _reject()
            template = {key: value for key, value in op.items() if key not in ('at', 'snapshot')}
            # Exact serialization is the equality key; no guessed state/material
            # key, approximate number, or unchecked hash can alias two templates.
            serialized = _dump(template)
            index = by_serialized_value.get(serialized)
            if index is None:
                palette.append(template)
                index = len(palette)
                by_serialized_value[serialized] = index
            references.append([index, *op['at']])
        full = self._full(row)
        compact = dict(full)
        del compact['ops']
        compact.update(mode='palette', snapshot=snapshot, palette=palette, refs=references)
        full_json, compact_json = _dump(full), _dump(compact)
        # No cross-row dictionary; a nonrepeating row can remain a full v3 row.
        result = compact_json if len(compact_json) < len(full_json) else full_json
        # All body operations still carry their genuine snapshot in a full v2
        # fallback. An old reducer never accepted this scope's v3 BEGIN, so a
        # byte-limit fallback cannot create an empty old snapshot commitment.
        return result if len(result) <= _MAX_WIRE_BYTES else _dump(row)


# Snapshot-local dictionaries deduplicate complete large FIELD VALUES, rather
# than requiring whole ops to match. Per-block lighting/signature/causes remain
# present even when a shared model or shape is referenced. No producer hash is
# accepted as value equality, and no game scope/content is removed at a cap.
_FIELD_RESERVED = _RESERVED | frozenset(('base', 'definitions', 'layouts'))
_MAX_VALUES = 4096
_MAX_SCOPE_WEIGHT = 4 * 1024 * 1024
_MAX_TOTAL_WEIGHT = 64 * 1024 * 1024
_MIN_VALUE_WEIGHT = 256


def _weight(value):
    if value is None or type(value) is bool:
        return 1
    if type(value) in (int, float):
        return 16
    if type(value) is str:
        return 32 + len(value.encode('utf-8'))
    if type(value) is list:
        return 64 + sum(16 + _weight(item) for item in value)
    if type(value) is dict:
        return 64 + sum(_weight(key) + _weight(item) for key, item in value.items())
    _reject()


class FieldDictionaryEncoder(SnapshotEncoder):
    def __init__(self, player):
        super().__init__(player)
        self.dictionaries = {}
        self.total_weight = 0

    @staticmethod
    def _full(row):
        result = dict(row)
        result.update(v=4, encoding=FIELD_ENCODING, mode='full', op_count=len(row['ops']))
        return result

    def _drop(self, key):
        old = self.dictionaries.pop(key, None)
        if old is not None:
            self.total_weight -= old['weight']

    def _event(self, row, event, key):
        encoded = super()._event(row, event, key)
        self._drop(key)
        if event['op'] == 'snapshot_begin' and key in self.scopes:
            self.dictionaries[key] = {'values': {}, 'count': 0, 'weight': 0}
        return encoded

    def encode_json(self, row):
        if not isinstance(row, dict) or row.get('t') != 'blocks' or row.get('v') != 2:
            return _dump(row)
        if (not isinstance(row.get('session'), str) or not row['session'] or
                not isinstance(row.get('dim'), str) or not row['dim'] or
                not _integer(row.get('seq')) or row['seq'] < 1):
            return _dump(row)
        ops, lifecycle = row.get('ops'), row.get('lifecycle', [])
        if not isinstance(ops, list) or not isinstance(lifecycle, list):
            return _dump(row)
        if len(ops) > _MAX_OPS:
            _reject()
        if any(key in row for key in _FIELD_RESERVED):
            return _dump(row)
        session, dimension = row['session'], row['dim']
        if self.session != session:
            self.scopes.clear()
            self.dictionaries.clear()
            self.total_weight = 0
            self.session = session
        for event in lifecycle:
            if isinstance(event, dict) and event.get('op') == 'world_unload':
                for key in list(self.scopes):
                    if key[:2] == (session, dimension):
                        self._drop(key)
                        del self.scopes[key]
        if not ops and len(lifecycle) == 1 and isinstance(lifecycle[0], dict):
            event = lifecycle[0]
            if event.get('op') in _SNAPSHOT_EVENTS:
                snapshot = event.get('snapshot')
                if not isinstance(snapshot, str) or not snapshot:
                    _reject()
                return self._event(row, event, (session, dimension, snapshot))
        if not ops or lifecycle:
            return _dump(row)
        first = ops[0]
        if not isinstance(first, dict) or not isinstance(first.get('snapshot'), str) or not first['snapshot']:
            return _dump(row)
        snapshot = first['snapshot']
        key = (session, dimension, snapshot)
        scope, dictionary = self.scopes.get(key), self.dictionaries.get(key)
        if scope is None or dictionary is None:
            return _dump(row)  # Reconnect never invents a missing BEGIN.

        layouts, by_layout, references, definitions = [], {}, [], []
        added, added_weight = {}, 0
        for op in ops:
            if (not isinstance(op, dict) or op.get('snapshot') != snapshot or
                    op.get('op') not in ('upsert', 'remove') or
                    not _coordinates(op.get('at'), 3) or not _inside(op['at'], scope[0])):
                _reject()
            fields = tuple(name for name in op if name not in ('at', 'snapshot'))
            if not all(type(name) is str for name in fields):
                _reject()
            layout = by_layout.get(fields)
            if layout is None:
                layouts.append(list(fields))
                layout = len(layouts)
                by_layout[fields] = layout
            ref = [layout, *op['at']]
            for name in fields:
                value = op[name]
                # Scalar/small values stay inline. Large strings/trees use exact
                # JSON equality; unknown keys, null/arrays, -0 and order survive.
                if isinstance(value, (dict, list)) or (type(value) is str and len(value) >= 224):
                    serialized = _dump(value)
                    index = dictionary['values'].get(serialized) or added.get(serialized)
                    if index is None:
                        weight = _weight(value)
                        if (weight >= _MIN_VALUE_WEIGHT and dictionary['count'] + len(definitions) < _MAX_VALUES
                                and dictionary['weight'] + added_weight + weight <= _MAX_SCOPE_WEIGHT
                                and self.total_weight + added_weight + weight <= _MAX_TOTAL_WEIGHT):
                            definitions.append(value)
                            index = dictionary['count'] + len(definitions)
                            added[serialized] = index
                            added_weight += weight
                    ref.append([1, index] if index is not None else [0, value])
                else:
                    ref.append([0, value])
            references.append(ref)
        compact = {name: value for name, value in row.items() if name != 'ops'}
        compact.update(v=4, encoding=FIELD_ENCODING, mode='fields', op_count=len(ops),
                       snapshot=snapshot, base=dictionary['count'], definitions=definitions,
                       layouts=layouts, refs=references)
        encoded = _dump(compact)
        if len(encoded) > _MAX_WIRE_BYTES:
            # No dictionary IDs are consumed by a fallback. The complete original
            # row remains valid inside this v4-BEGIN scope and never gains ACK.
            full = _dump(self._full(row))
            return full if len(full) <= _MAX_WIRE_BYTES else _dump(row)
        dictionary['values'].update(added)
        dictionary['count'] += len(definitions)
        dictionary['weight'] += added_weight
        self.total_weight += added_weight
        return encoded
