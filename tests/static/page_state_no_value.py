#!/usr/bin/env python3
"""The page-state script of the locked pwa package names a DevTools answer
with no value (quire#1141, pwa#335; keyword: android-smoke).

The share smoke's evidence step died with KeyError: 'value' on a reply that
held no value, so the log never said what the page held. The package writes
that script into smoke-test.sh as a heredoc of python3 (devtools_eval). This
test takes its text from the locked package's source (the archive bats.lock names,
read from the package repository, BATS_REPOSITORY in CI and locally; the strings of the head the named form writes), runs it for real against a
stand-in DevTools (an HTTP listing and a WebSocket that answers one frame),
and fails unless each answer is named in the file the script writes:
a result with no value (type and description), an exception, a protocol
error, and a value. The old form's answer line is the control: run against
the same reply with no value, it must die with KeyError.

usage: page_state_no_value.py [<quire root> [<package repository>]]
(the repository defaults to $BATS_REPOSITORY; with neither, the test fails)
"""
import hashlib
import json
import os
import re
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import zipfile

STRING = re.compile(r'\$B\.bput\(b, "((?:[^"\\]|\\.)*)"\)')
ESCAPES = {'n': '\n', 't': '\t', '"': '"', '\\': '\\'}


def unescape(text):
    return re.sub(r'\\(.)', lambda m: ESCAPES.get(m.group(1), m.group(0)), text)


def function_strings(source, name):
    """The strings the function `name` puts, in order."""
    start = re.search(r'^fn %s\b' % re.escape(name), source, re.M)
    if not start:
        raise SystemExit('the locked pwa package has no function %s' % name)
    end = re.search(r'^(?:fn |\(\*)', source[start.end():], re.M)
    body = source[start.end():start.end() + end.start()] if end else source[start.end():]
    return [unescape(s) for s in STRING.findall(body)]


def script_text(source, answer):
    """The python of the DOM heredoc, with the given answer function's lines."""
    pre = function_strings(source, '_smoke_head_a2_pre')
    post = function_strings(source, '_smoke_head_a2_post')
    begin = next(i for i, line in enumerate(pre) if line.rstrip().endswith("<<'DOM' || {"))
    finish = post.index('DOM\n')
    lines = pre[begin + 1:] + function_strings(source, answer) + post[:finish]
    return ''.join(lines)


def frame(text):
    data = text.encode()
    n = len(data)
    if n < 126:
        return bytes([0x81, n]) + data
    return bytes([0x81, 126]) + struct.pack('>H', n) + data


def run(script, reply):
    """Runs the script against a stand-in that answers `reply`; returns (exit, output file text, stderr)."""
    port_socket = socket.socket()
    port_socket.bind(('127.0.0.1', 0))
    port = port_socket.getsockname()[1]
    port_socket.close()

    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(('127.0.0.1', port))
    server.listen(4)
    server.settimeout(30)

    def accept_loop():
        while True:
            try:
                conn, _ = server.accept()
            except OSError:
                return
            with conn:
                request = b''
                while b'\r\n\r\n' not in request:
                    chunk = conn.recv(1)
                    if not chunk:
                        break
                    request += chunk
                if request.startswith(b'GET /json'):
                    body = json.dumps([{'type': 'page', 'url': 'https://localhost/',
                                        'webSocketDebuggerUrl': 'ws://127.0.0.1:%d/devtools/page/1' % port}]).encode()
                    conn.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n' % len(body) + body)
                else:
                    conn.sendall(b'HTTP/1.1 101 Switching Protocols\r\n\r\n')
                    first, second = conn.recv(2)
                    n = second & 0x7f
                    if n == 126:
                        n = struct.unpack('>H', conn.recv(2))[0]
                    remaining = 4 + n
                    while remaining > 0:
                        remaining -= len(conn.recv(remaining))
                    conn.sendall(frame(json.dumps(reply)))

    thread = threading.Thread(target=accept_loop, daemon=True)
    thread.start()
    with tempfile.TemporaryDirectory() as work:
        out = os.path.join(work, 'dom.html')
        done = subprocess.run(
            [sys.executable, '-B', '-I', '-c', script, str(port), out, 'document.title', ''],
            env={'PROBE_TEXT': 'Chapter 1'}, capture_output=True, text=True, timeout=60)
        text = open(out, encoding='utf-8').read() if os.path.exists(out) else None
    server.close()
    return done.returncode, text, done.stderr


def locked_source(root, repository):
    """src/lib.bats of the pwa archive bats.lock names, from the package repository.

    The archive is <repository>/pwa/pwa_<version>.bats (a zip) and must hash to
    the lock's sha256, so the text tested is the locked package's."""
    lock = next(l for l in open(os.path.join(root, 'bats.lock'), encoding='utf-8') if l.startswith('pwa '))
    version, digest = lock.split()[1:3]
    if not repository:
        raise SystemExit('no package repository: pass it or set BATS_REPOSITORY')
    archive = os.path.join(repository, 'pwa', 'pwa_%s.bats' % version)
    data = open(archive, 'rb').read()
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit('%s does not hash to the sha256 bats.lock names' % archive)
    with zipfile.ZipFile(archive) as zipped:
        return version, zipped.read('src/lib.bats').decode('utf-8')


def main(root, repository):
    version, source = locked_source(root, repository)
    named = script_text(source, '_smoke_head_a2_named_answer')
    old = script_text(source, '_smoke_head_a2_old_answer')
    no_value = {'id': 1, 'result': {'result': {'type': 'undefined'}}}
    cases = [
        ('no value', no_value, 'DevTools answered with no value: type "undefined", description null'),
        ('no value with a description', {'id': 1, 'result': {'result': {'type': 'object', 'subtype': 'null', 'description': 'null'}}},
         'DevTools answered with no value: type "object", description "null"'),
        ('exception', {'id': 1, 'result': {'result': {'type': 'object'}, 'exceptionDetails': {'text': 'Uncaught', 'exception': {'description': 'ReferenceError: x'}}}},
         'DevTools answered with an exception: text "Uncaught", description "ReferenceError: x"'),
        ('protocol error', {'id': 1, 'error': {'code': -32000, 'message': 'no'}},
         'DevTools answered with an error: {"code": -32000, "message": "no"}'),
        ('value', {'id': 1, 'result': {'result': {'type': 'string', 'value': 'hello'}}}, 'hello'),
    ]
    failed = 0
    for name, reply, expected in cases:
        code, text, error = run(named, reply)
        if code == 0 and text is not None and expected in text:
            print('ok   %s: the file says %r' % (name, expected))
        else:
            failed += 1
            print('FAIL %s: exit %s, file %r, stderr %s' % (name, code, text, error.strip()[-300:]))
    # the control: the old form's answer raises KeyError on a reply with no value
    code, text, error = run(old, no_value)
    if code != 0 and 'KeyError' in error:
        print('ok   control: the old form dies with KeyError on a reply with no value')
    else:
        failed += 1
        print('FAIL control: the old form did not die with KeyError (exit %s): the test cannot see the fault' % code)
    digest = hashlib.sha256(named.encode()).hexdigest()[:12]
    print('pwa %s, page-state script %s: %d failure(s)' % (version, digest, failed))
    return 1 if failed else 0


if __name__ == '__main__':
    here = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else here,
                  sys.argv[2] if len(sys.argv) > 2 else os.environ.get('BATS_REPOSITORY')))
