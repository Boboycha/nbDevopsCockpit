# SFTP idle refresh smoke test

Build SFTPIdleSmoke.dproj with the same Synapse search path and libssh2
runtime as the client. Install Paramiko in a test Python environment.
Run from this directory, replacing the executable path with the build output.

    python fixture.py ./SFTPIdleSmoke stall 6000
    python fixture.py ./SFTPIdleSmoke stall 34000
    python fixture.py ./SFTPIdleSmoke healthy 34000

The fixture listens on an ephemeral loopback port with a disposable key.
It returns an empty directory and never maps requests to the host filesystem.
In stall mode the original session stops replying after its first listing.
A fresh session must complete refresh within five seconds. The shorter test
covers the pre-command probe and the longer one covers background detection.
Healthy mode deliberately returns a permission error for stat. This still
proves the server is responsive and must not trigger a second connection.
