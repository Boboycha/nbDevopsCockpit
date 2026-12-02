# Code editor document switching smoke test

Exercises full document replacement in `TnbCodeEditor` with shell syntax:
200 lines, a shorter first line, an empty document, then repeated switches.
Each replacement retains read-only state and a clean document. The test starts
with an editor selection and compares text after line-ending normalization.

Arguments: `<result-log> [FMX-style-file]`.

Build this project for Win64 or OSXARM64 through RAD Studio MSBuild. Run the
macOS executable in an FMX application bundle in the logged-in GUI session.
macOS sends native mouse events to the load button; Windows invokes the same
load action from the timer. Success is `DOCUMENT SWITCH PASS` after nine loads.

This covers stale syntax and selection ranges surviving `MM_MEMO_LINES_CLEAR`:
CoreText could receive attributes from the old document while constructing the
new shorter document, before `MM_MEMO_LINES_CHANGED` cleared the cache.
