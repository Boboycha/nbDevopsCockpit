# Terminal reconnect regression

Build TerminalReconnectSmoke.dproj with RAD Studio MSBuild (Win64).
Set SYNAPSE_ROOT to your Synapse checkout if it is not vendored.
Run bin/TerminalReconnectSmoke/Win64/TerminalReconnectSmoke.exe.

The offline FMX fixture reuses the same terminal and SSH client for ten
connected callbacks, including alternate screen, mouse tracking, application
cursor keys, bracketed paste and an incomplete CSI sequence. It checks clean
new-session modes and preserved, bounded main-screen history. Ctrl+C encoding
is also checked. No network connection is opened.

SSHWriteSmoke separately exercises stalled transport writes. Neither fixture
replaces a real sleep/wake acceptance check on macOS: reconnect after sleep,
move/click the mouse, type, and interrupt a command with Ctrl+C. Existing
scrollback should remain accessible, with no mouse escape text in the shell.
