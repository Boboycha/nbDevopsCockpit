"""Run with Python + Paramiko and the built SFTPIdleSmoke executable."""
import secrets
import socket
import subprocess
import sys
import threading
import time

import paramiko

key = paramiko.RSAKey.generate(2048)
token = secrets.token_hex(16)
connections = []
probes = []
mode = sys.argv[2]


class Auth(paramiko.ServerInterface):
    def check_auth_password(self, username, password):
        if username == "fixture" and password == token:
            return paramiko.AUTH_SUCCESSFUL
        return paramiko.AUTH_FAILED

    def check_channel_request(self, kind, chanid):
        return paramiko.OPEN_SUCCEEDED if kind == "session" else paramiko.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED


class Files(paramiko.SFTPServerInterface):
    listed = False

    def list_folder(self, path):
        if self.listed and mode == "stall":
            time.sleep(80)
        self.listed = True
        return []

    def stat(self, path):
        probes.append(path)
        if mode == "stall":
            time.sleep(80)
        return paramiko.SFTP_PERMISSION_DENIED


def serve(listener):
    while True:
        conn, _ = listener.accept()
        transport = paramiko.Transport(conn)
        connections.append(transport)
        transport.add_server_key(key)
        transport.set_subsystem_handler("sftp", paramiko.SFTPServer, Files)
        transport.start_server(server=Auth())


listener = socket.socket()
listener.bind(("127.0.0.1", 0))
listener.listen()
threading.Thread(target=serve, args=(listener,), daemon=True).start()
result = subprocess.run([sys.argv[1], str(listener.getsockname()[1]), token, sys.argv[3]], timeout=85)
print("Sessions:", len(connections), "probes:", len(probes))
if result.returncode or len(connections) != (2 if mode == "stall" else 1) or not probes:
    sys.exit(1)
