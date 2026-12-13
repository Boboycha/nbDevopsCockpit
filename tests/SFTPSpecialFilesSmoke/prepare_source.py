"""Prepare real POSIX special entries in a new synthetic source directory."""
import os
from pathlib import Path
import socket
import sys

if len(sys.argv) not in (2, 3) or (len(sys.argv) == 3 and sys.argv[2] != "--socket-only"):
    raise SystemExit("Usage: python3 prepare_source.py <new-source-directory> [--socket-only]")
if os.name != "posix":
    raise SystemExit("POSIX is required for a Unix-domain socket and FIFO")
root = Path(sys.argv[1]).absolute()
if root.exists():
    raise SystemExit("Source directory must be new")
root.mkdir(parents=True)
(root / "nested").mkdir()
(root / "root.bin").write_bytes(bytes((i * 37 + 11) % 256 for i in range(131089)))
(root / "nested" / "data.bin").write_bytes(b"synthetic nested contents\x00\xff\n" * 131)
with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
    sock.bind(str(root / "pg-tuning"))
# Closing the socket leaves its filesystem entry for classification/copy tests.
if len(sys.argv) == 2:
    os.mkfifo(root / "queue.pipe", 0o600)
print("SPECIAL SOURCE PREPARE PASS")
