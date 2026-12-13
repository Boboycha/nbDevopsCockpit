# Recursive copy with real POSIX special files

Console fixture for the real TnbSFTPTransfer folder-copy worker. No application,
profile or database is involved. Local mode uses no credentials/network. Remote
mode explicitly connects only to the host/user/key-file supplied by the caller.
Connection details and raw transport messages are not written to result.log.

Prepare a source on POSIX (use a short path for the Unix socket path limit):

```sh
python3 prepare_source.py /tmp/special-source-new
```

The source contains deterministic root.bin (131089 bytes, (i*37+11)%256),
nested/data.bin (b'synthetic nested contents\x00\xff\n' repeated 131 times),
pg-tuning (Unix socket) and queue.pipe (FIFO). No background server is required.
Do not replace these with
fake regular files: local mode checks lstat type bits; remote mode checks actual
TnbSFTPRawSession.ListDir entries/Permissions before downloading.

Build with RAD Studio configured:

```powershell
msbuild SFTPSpecialFilesSmoke.dproj /t:Build /p:Platform=Win64 /p:SYNAPSE_ROOT=..\..\third_party\synapse /v:minimal /nologo
```

Supply the matching libssh2 runtime beside the executable. Local native POSIX:

```sh
SFTPSpecialFilesSmoke /tmp/special-output-new /tmp/special-source-new
```

Explicit remote download (port 22, an unencrypted synthetic test key):

```text
SFTPSpecialFilesSmoke <new-local-output> <remote-source-path> <host> <user> <key-file>
```

The target is newoutput/copy, distinct/non-nested with the local source. Require
exit zero, SFTP SPECIAL FILES PASS and SFTP SPECIAL FILES EXIT PASS in result.log.
Checks require one successful completion, no error callback, skipped count two,
exact bytes in both ordinary files and no special destination entries. Symlinks,
unknown type handling and empty directories are outside this fixture.

An isolated original-source build can prepend `/p:BaselineSource=<directory>`
and define `/p:DCC_Define=BASELINE` (SPECIAL_FILES_BASELINE is also accepted) with separate executable/DCU
outputs. This avoids referencing the new skipped-count property and instead
requires a genuine transfer error (plus BASELINE PASS/EXIT PASS). Prepare a
separate baseline source using `prepare_source.py <new-source> --socket-only`.
Never run old transfer code against a FIFO: an OS/server blocking open may not
be cancellable. Baseline mode requires the real socket and refuses queue.pipe
before starting transfer. Fixed mode requires both types and count two.
The fixture gives transfer 60 seconds, then cancels/drains for 15 seconds. If
still blocked it exits the test process with code 2 before destroying an owner
under an active worker. A timeout is a failure, never a PASS.

This fixture does not install, modify or restart any working application.
