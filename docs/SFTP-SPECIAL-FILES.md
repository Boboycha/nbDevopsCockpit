# Special files during recursive copy

Recursive transfers copy ordinary file contents and recurse into directories.
Known Unix sockets, FIFOs, character devices and block devices are skipped:
these entries are runtime interfaces rather than ordinary file contents.
Opening a FIFO can block; trying to read a socket through SFTP normally fails.

Remote classification uses the type bits in the SFTP permissions attribute.
`TnbSFTPRawSession.ListDir` retains those bits in `TSFTPEntry.Permissions` when
the server supplies the corresponding attribute flag. Native POSIX local
scanning checks file attributes before querying size or opening the entry.

`TnbSFTPTransfer.LastSkippedSpecialFileCount` exposes the completed job's skip
count inside `OnDone` and `OnError`. It resets when a new job starts. Skipping a
known special entry does not turn a successful folder copy into an error;
ordinary read/write errors still use `OnError`. A consumer can aggregate counts
across a batch and show that some entries were intentionally omitted.

This change preserves existing symbolic-link and unknown-type behavior. It does
not implement socket/device recreation, symlink preservation or empty-directory
enhancements. Device-node classification is implemented, but the integration
fixture creates only a socket and FIFO and needs no privileged operations.

`tests/SFTPSpecialFilesSmoke` prepares real POSIX entries and checks actual local
or SFTP folder-copy workers, exact bytes of regular files, skipped count and
absence of special outputs. Its socket-only baseline avoids opening an original
unfiltered FIFO, which could block in the operating system.
