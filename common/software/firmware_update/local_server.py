"""Front end for programs on the same board: a socket that only root can open.

One request per connection, a line of JSON, and one line as the answer:
    {"command": "status"}
    {"command": "install", "package": "/tmp/update.tar"}      answers when it is done
"""

import json
import os
import socket
import socketserver

from .bundle import MAX_PACKAGE


def handle(manager, request: dict) -> dict:
    if request.get("command") == "status":
        return manager.status()
    if request.get("command") == "install":
        with open(request["package"], "rb") as f:
            return manager.apply(f.read(MAX_PACKAGE + 1))
    return {"ok": False, "error": "unknown command"}


def make_server(path: str, manager) -> socketserver.ThreadingUnixStreamServer:
    class Handler(socketserver.StreamRequestHandler):
        timeout = 10

        def handle(self):
            try:
                answer = handle(manager, json.loads(self.rfile.readline(4096)))
            except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
                answer = {"ok": False, "error": f"{type(exc).__name__}: {exc}"}
            try:
                self.wfile.write(json.dumps(answer).encode() + b"\n")
            except OSError:
                pass                           # the client did not wait; the result is in status

    class Server(socketserver.ThreadingUnixStreamServer):
        daemon_threads = True

    if os.path.lexists(path):
        os.unlink(path)
    old = os.umask(0o177)
    try:
        return Server(path, Handler)
    finally:
        os.umask(old)


def request(path: str, **message) -> dict:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.connect(path)
        s.sendall(json.dumps(message).encode() + b"\n")
        with s.makefile("rb") as f:
            return json.loads(f.readline())
