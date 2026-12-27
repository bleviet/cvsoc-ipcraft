"""Front end for programs on the same board: a socket that only root can open, and one group
of users if you name it. For such users name the only package that they may install, too:
this service runs as root and would open any file for them.

One request per connection, a line of JSON, and one line as the answer:
    {"command": "status"}
    {"command": "install", "package": "/tmp/update.tar"}      answers when it is done
    {"command": "install", "package": …, "sha256": "…"}       only if it is this one
"""

import json
import os
import shutil
import socket
import socketserver
import stat
import threading

from .bundle import MAX_PACKAGE


def read_file(path: str) -> bytes:
    """Only a plain file: no link to another one, and nothing that lets us wait for ever."""
    with open(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC), "rb") as f:
        if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
            raise ValueError("not a plain file")
        return f.read(MAX_PACKAGE + 1)


def make_server(path: str, manager, group: str = "",
                package: str = "") -> socketserver.ThreadingUnixStreamServer:
    installing = threading.Lock()          # also while reading: only one package in memory

    def handle(manager, request: dict) -> dict:
        if request.get("command") == "status":
            return manager.status()
        if request.get("command") != "install":
            return {"ok": False, "error": "unknown command"}
        if package and request["package"] != package:
            return {"ok": False, "error": "only one package can be installed from here"}
        if not installing.acquire(blocking=False):
            return {"ok": False, "status": "busy", "reason": "another update is under way"}
        try:
            return manager.apply(read_file(request["package"]), str(request.get("sha256", "")))
        finally:
            installing.release()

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
        server = Server(path, Handler)
    finally:
        os.umask(old)
    if group:
        shutil.chown(path, group=group)
        os.chmod(path, 0o660)
    return server


def request(path: str, **message) -> dict:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.connect(path)
        s.sendall(json.dumps(message).encode() + b"\n")
        with s.makefile("rb") as f:
            return json.loads(f.readline())
