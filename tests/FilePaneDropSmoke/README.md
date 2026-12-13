# File-pane drop callback capture/reentrancy

Visible FMX fixture with two actual TnbFilePane controls and deterministic
in-memory directory sources. No SSH, real files/profiles, database, working app
or modal dialog is used. Only a new result directory/log is created.

```powershell
msbuild FilePaneDropSmoke.dproj /t:Build /p:Platform=Win64 /p:SYNAPSE_ROOT=..\..\third_party\synapse /v:minimal /nologo
./out/Win64/FilePaneDropSmoke.exe ./out/fixture
```

Require exit zero, FILE PANE DROP PASS and FILE PANE DROP EXIT PASS in result.log.
Native OSXARM64 follows ordinary visible FMX fixture bundle/GUI-session conventions.
The fixture displays and closes only its own test window.

Calls protected MouseDown/Move/Up through an access descendant of the real
TnbFileListView subtype, so its overrides and inherited UniList/FMX logic run.
Coordinates come from actual LocalToScreen/ScreenToLocal transforms after the
form is visible. Root.Captured must be nil inside OnFileDrop, while the selected
source entry must remain intact. Ordinary clicks retain selection behavior.

A second scenario starts a drag from the opposite list inside the first drop
callback. Its MouseUp happens after the first handler returns. The new drag's
capture and static state must survive, and the second callback must also enter
without capture. This detects cleanup after callbacks that erases reentrant state.

For an isolated original-source build prepend `/p:BaselineSource=<directory>`
and use separate DCC_ExeOutput/DCC_DcuOutput paths. `--expect-baseline` requires
the original held-capture callback and erased reentrant drag state. Require
FILE PANE DROP BASELINE PASS plus EXIT PASS. Without the switch the baseline
must fail deterministically on the held-capture assertion; no actual modal hang
is needed. Do not interpret these method-dispatch checks as native mouse/modal
acceptance, which remains a separate Mac runtime verification.

Optional fixed-only macOS modal acceptance:

```text
FilePaneDropSmoke <newoutput> --native-dialog
```

The first actual drop callback verifies capture is nil, flushes
`NATIVE DIALOG SHOW` to result.log, then calls the real synchronous native
overwrite confirmation (synthetic fixture only, Yes/No with default No).
The operator/authorized native test helper must press No in this test app.
The fixture requires mrNo, logs `NATIVE DIALOG RETURNED NO`, then completes the
usual scenarios and normal PASS/EXIT markers. No files are overwritten.
There is deliberately no timer that dismisses the modal: real native input and
successful return are the acceptance evidence. The option is rejected on
Windows and in combination with --expect-baseline, before opening the test UI.
Never run the modal test against original/baseline component sources.
