"""Developer commands enter vanilla MC through the original supervisor's server pipe."""
import re
import time
import uuid
from pathlib import Path

from installer.core import (PlayerError, atomic_json, fail, get_state, operation_lock,
                            owned_path, read_json)


IDENTIFIER = re.compile(r'[a-f0-9]{32}')


def _identifier(value, title):
    if not isinstance(value, str) or not IDENTIFIER.fullmatch(value):
        fail('DEVELOPER_CONSOLE_ID', title + ' 必须是32位小写十六进制标识。')
    return value


def _command(value):
    if not isinstance(value, str):
        fail('DEVELOPER_CONSOLE_COMMAND', '需要一条原版 MC 控制台命令。')
    value = value.strip().removeprefix('/')
    if not value or len(value.encode('utf-8')) > 32768 or any(ord(c) < 32 for c in value):
        fail('DEVELOPER_CONSOLE_COMMAND', '控制台命令必须为单行且不超过32768字节。')
    return value


def _paths(root, token, request_id):
    directory = owned_path(root, '.palcraft/control/' + token + '.mc-console')
    return directory, directory / (request_id + '.request.json'), directory / (request_id + '.result.json')


def request_console(root, command=None, request_id=None, token=None, dry_run=False, timeout=10):
    root = Path(root).absolute()
    get_state(root)
    session = read_json(root / '.palcraft/session.json', {})
    token = _identifier(token or session.get('token'), 'boot token')
    if command is None and request_id is None:
        fail('DEVELOPER_CONSOLE_COMMAND', '提交需要 --mc-command；查询需要 --request-id。')
    request_id = _identifier(request_id or uuid.uuid4().hex, 'request_id')
    command = _command(command) if command is not None else None
    directory, request_path, result_path = _paths(root, token, request_id)
    if not 0 <= timeout <= 60:
        fail('DEVELOPER_CONSOLE_TIMEOUT', '等候时间必须在0到60秒之间。')
    plan = {'ok': True, 'dry_run': dry_run, 'token': token, 'request_id': request_id,
            'command': command, 'request_path': str(request_path), 'result_path': str(result_path),
            'game_result_verified': False}
    if dry_run:
        return dict(plan, action='query_original_console_receipt' if command is None else 'submit_owned_MC_console_command')
    with operation_lock(root):
        previous = read_json(request_path, {})
        receipt = read_json(result_path, {})
        known_command = (previous or receipt).get('command')
        if command is not None and known_command is not None and known_command != command:
            fail('DEVELOPER_CONSOLE_REUSE', '同一 request_id 不能换成另一条命令。')
        if command is not None and not previous and not receipt:
            if token != session.get('token') or session.get('phase') != 'running' or session.get('launch_mode') != 'full':
                fail('DEVELOPER_CONSOLE_SESSION', '新开发命令需要当前完整运行的单机会话。')
            directory.mkdir(parents=True, exist_ok=True)
            atomic_json(request_path, {'schema': 1, 'token': token, 'request_id': request_id,
                                      'command': command, 'requested_unix': time.time()})
        elif command is None and not previous and not receipt:
            fail('DEVELOPER_CONSOLE_MISSING', '这个 boot 中没有该控制台请求。')
    deadline = time.monotonic() + timeout
    while True:
        receipt = read_json(result_path, {})
        if receipt and receipt.get('state') != 'dispatching':
            return receipt
        if time.monotonic() >= deadline:
            return dict(plan, ok=False, state=receipt.get('state', 'pending'),
                        submission_unknown=bool(receipt), action='query_same_request_id')
        time.sleep(.1)


class OwnedDeveloperConsole:
    def __init__(self, supervisor):
        self.owner = supervisor
        self.directory = owned_path(supervisor.root, '.palcraft/control/' + supervisor.token + '.mc-console')

    def tick(self):
        if not self.directory.is_dir():
            return
        for request_path in sorted(self.directory.glob('*.request.json')):
            request_id = request_path.name.removesuffix('.request.json')
            if not IDENTIFIER.fullmatch(request_id):
                continue
            result_path = self.directory / (request_id + '.result.json')
            # A dispatching result is deliberately terminal for dispatch: a crash between
            # the pipe write and final receipt leaves an unknown outcome, never a retry.
            if result_path.exists():
                continue
            receipt = {'schema': 1, 'token': self.owner.token, 'request_id': request_id,
                       'game_result_verified': False}
            attempted_write = False
            try:
                request = read_json(request_path)
                if request.get('token') != self.owner.token or request.get('request_id') != request_id:
                    fail('DEVELOPER_CONSOLE_SESSION', '请求标识与原监督器 boot 不一致。')
                command = _command(request.get('command'))
                receipt['command'] = command
                profile = get_state(self.owner.root)['profile']
                journal = self.owner.journal
                if (self.owner.closing or self.owner.observing or self.owner.should_close()
                        or self.owner.session.get('phase') != 'running'
                        or profile.get('pal_entry_mode') != 'singleplayer'
                        or profile['connection']['transport'] != 'local' or journal is None):
                    fail('DEVELOPER_CONSOLE_SESSION', '原单机监督器当前不能提交开发命令。')
                child = journal.roles.get('mc_server')
                if child is None or child.poll() is not None or child.stdin is None:
                    fail('DEVELOPER_CONSOLE_SERVER', '原监督器没有仍运行的 MC server Popen/stdin。')
                from launcher.runtime import process_identity
                log_path = self.owner.root / '.palcraft/logs/mc_server.log'
                receipt.update(server_pid=child.pid, server_identity=process_identity(child.pid),
                               server_created_by_this_supervisor=True, stdout_log=str(log_path),
                               stdout_offset_before=log_path.stat().st_size if log_path.is_file() else 0,
                               state='dispatching', ok=None, dispatch_started_unix=time.time())
                atomic_json(result_path, receipt)
                payload = (command + '\n').encode('utf-8')
                attempted_write = True
                written = child.stdin.write(payload)
                child.stdin.flush()
                if written != len(payload):
                    fail('DEVELOPER_CONSOLE_PIPE', '原 stdin 写入长度不完整，结果未知。')
                receipt.update(state='submitted', ok=True, submitted_unix=time.time(), bytes_written=written,
                               completion_basis='Original owned Popen stdin write and flush only')
            except (PlayerError, OSError, ValueError, TypeError) as error:
                receipt.update(state='failed', ok=False, submission_unknown=attempted_write,
                               code=getattr(error, 'code', 'DEVELOPER_CONSOLE_IO'), message=str(error))
            atomic_json(result_path, receipt)
            break
