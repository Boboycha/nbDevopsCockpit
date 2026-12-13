program FilePaneDropSmoke;
{$APPTYPE CONSOLE}

uses
  System.SysUtils, System.Classes, System.Types, System.UITypes, System.IOUtils,
  FMX.Forms, FMX.Types, FMX.Controls, FMX.Layouts, FMX.Dialogs,
  FMX.DialogService.Sync,
  UniList.Control, nbFilePane;

type
  TFileListAccess = class(TnbFileListView);
  TFixtureSource = class(TnbFileSourceBase)
  public
    procedure ListDir(const APath: string); override;
    function ParentDir(const APath: string): string; override;
    function Combine(const ADir,AName:string):string;override;
    procedure MakeDir(const APath:string);override;
    procedure CreateFile(const APath:string);override;
    procedure Rename(const AOldPath,ANewPath:string);override;
    procedure Delete(const APath:string;AIsDir:Boolean);override;
  end;
  TProbe = class(TForm)
  private
    LeftPane,RightPane:TnbFilePane;
    LeftList,RightList:TnbFileListView;
    Timer:TTimer;
    DropCount:Integer;
    SawCaptured,Reenter,ReentryStarted:Boolean;
    NativeDialogReturned:Boolean;
    procedure Tick(Sender:TObject);
    procedure Dropped(Sender:TObject;Source:TnbFilePane);
    procedure Error(Sender:TObject;E:Exception);
    procedure BeginDrag(Source,Target:TnbFileListView);
    procedure EndDrag(Source,Target:TnbFileListView);
    procedure NormalClick;
  public
    constructor Create(AOwner:TComponent);override;
  end;

var Output:TextFile;ExpectBaseline,NativeDialog,Failed:Boolean;Checks:Integer;

procedure Log(const S:string);
begin Writeln(Output,S);Flush(Output);end;

procedure Check(Value:Boolean;const Message:string);
begin
  if not Value then raise Exception.Create('FAIL '+Message);
  Inc(Checks);Log('PASS '+Message);
end;

procedure TFixtureSource.ListDir(const APath:string);
var Entries:TnbFileEntryArray;
begin
  SetLength(Entries,2);
  Entries[0]:=Default(TnbFileEntry);Entries[0].Name:='fixture.bin';Entries[0].Size:=123;
  Entries[1]:=Default(TnbFileEntry);Entries[1].Name:='second.bin';Entries[1].Size:=456;
  DoListing(APath,Entries);
end;
function TFixtureSource.ParentDir(const APath:string):string;
begin Result:='';end;
function TFixtureSource.Combine(const ADir,AName:string):string;
begin Result:=ADir+'/'+AName;end;
procedure TFixtureSource.MakeDir(const APath:string);
begin raise Exception.Create('fixture does not modify files');end;
procedure TFixtureSource.CreateFile(const APath:string);
begin raise Exception.Create('fixture does not modify files');end;
procedure TFixtureSource.Rename(const AOldPath,ANewPath:string);
begin raise Exception.Create('fixture does not modify files');end;
procedure TFixtureSource.Delete(const APath:string;AIsDir:Boolean);
begin raise Exception.Create('fixture does not modify files');end;

function FindList(Owner:TComponent):TnbFileListView;
begin
  Result:=nil;
  if Owner is TnbFileListView then Exit(TnbFileListView(Owner));
  for var I:=0 to Owner.ComponentCount-1 do
  begin Result:=FindList(Owner.Components[I]);if Result<>nil then Exit;end;
end;

function RowPoint(List:TnbFileListView;const Name:string):TPointF;
begin
  for var I:=0 to List.Items.Count-1 do
    if List.Items[I].FieldAsString('name','')=Name then
      Exit(PointF(100,List.ListHeaderHeight+(I+0.5)*List.ListRowHeight-List.ScrollY));
  raise Exception.Create('fixture row not found');
end;

constructor TProbe.Create(AOwner:TComponent);
begin
  inherited CreateNew(AOwner);SetBounds(100,100,1080,650);
  Application.OnException:=Error;
  LeftPane:=TnbFilePane.Create(Self);LeftPane.Parent:=Self;
  LeftPane.Align:=TAlignLayout.Left;LeftPane.Width:=520;
  RightPane:=TnbFilePane.Create(Self);RightPane.Parent:=Self;
  RightPane.Align:=TAlignLayout.Client;
  LeftPane.SetSource(TFixtureSource.Create);LeftPane.Navigate('/fixture-left');
  RightPane.SetSource(TFixtureSource.Create);RightPane.Navigate('/fixture-right');
  LeftPane.OnFileDrop:=Dropped;RightPane.OnFileDrop:=Dropped;
  LeftList:=FindList(LeftPane);RightList:=FindList(RightPane);
  Check((LeftList<>nil) and (RightList<>nil),'actual file-list subtypes found');
  Timer:=TTimer.Create(Self);Timer.Enabled:=False;Timer.Interval:=500;Timer.OnTimer:=Tick;
end;

procedure TProbe.BeginDrag(Source,Target:TnbFileListView);
var Start,Finish:TPointF;
begin
  Start:=RowPoint(Source,'fixture.bin');
  Finish:=Source.ScreenToLocal(Target.LocalToScreen(RowPoint(Target,'fixture.bin')));
  TFileListAccess(Source).MouseDown(TMouseButton.mbLeft,[ssLeft],Start.X,Start.Y);
  Check((Captured<>nil) and (Captured.GetObject=Source),'source list owns real root capture after MouseDown');
  TFileListAccess(Source).MouseMove([ssLeft],Finish.X,Finish.Y);
end;

procedure TProbe.EndDrag(Source,Target:TnbFileListView);
var Finish:TPointF;
begin
  Finish:=Source.ScreenToLocal(Target.LocalToScreen(RowPoint(Target,'fixture.bin')));
  TFileListAccess(Source).MouseUp(TMouseButton.mbLeft,[],Finish.X,Finish.Y);
end;

procedure TProbe.Dropped(Sender:TObject;Source:TnbFilePane);
begin
  Inc(DropCount);SawCaptured:=SawCaptured or (Captured<>nil);
  if Odd(DropCount) then Check((Sender=RightPane) and (Source=LeftPane),'right target receives left source')
  else Check((Sender=LeftPane) and (Source=RightPane),'left target receives reentrant right source');
  var Entries:=Source.SelectedEntries;
  Check((Length(Entries)=1) and (Entries[0].Name='fixture.bin'),'selected source file is intact inside callback');
  if NativeDialog and not Reenter and (DropCount=1) then
  begin
    {$IFDEF MACOS}
    Check(Captured=nil,'native dialog enters only after root capture is released');
    Log('NATIVE DIALOG SHOW: awaiting No in this test application only');
    var Answer:=TDialogServiceSync.MessageDialog('Overwrite synthetic fixture?',
      TMsgDlgType.mtConfirmation,[TMsgDlgBtn.mbYes,TMsgDlgBtn.mbNo],TMsgDlgBtn.mbNo,0);
    Log('NATIVE DIALOG RESULT '+Answer.ToString);
    Check(Answer=mrNo,'native overwrite dialog returned No');
    NativeDialogReturned:=True;
    Log('NATIVE DIALOG RETURNED NO');
    {$ELSE}
    raise Exception.Create('native dialog mode requires macOS');
    {$ENDIF}
  end;
  if Reenter and (DropCount=1) then
  begin
    BeginDrag(RightList,LeftList);
    ReentryStarted:=True;
  end;
end;

procedure TProbe.NormalClick;
var P:TPointF;Before:Integer;
begin
  Before:=DropCount;P:=RowPoint(LeftList,'second.bin');
  TFileListAccess(LeftList).MouseDown(TMouseButton.mbLeft,[ssLeft],P.X,P.Y);
  TFileListAccess(LeftList).MouseUp(TMouseButton.mbLeft,[],P.X,P.Y);
  var Entries:=LeftPane.SelectedEntries;
  Check((Length(Entries)=1) and (Entries[0].Name='second.bin'),'ordinary click still selects the requested file');
  Check((DropCount=Before) and (Captured=nil),'ordinary click does not drop or leave capture');
end;

procedure TProbe.Error(Sender:TObject;E:Exception);
begin
  Failed:=True;Log(E.ClassName+': '+E.Message);
  Application.Terminate;CheckSynchronize;
end;

procedure TProbe.Tick(Sender:TObject);
begin
  Timer.Enabled:=False;
  try
    Log('SCENARIO root capture inside drop callback');
    DropCount:=0;SawCaptured:=False;Reenter:=False;
    BeginDrag(LeftList,RightList);EndDrag(LeftList,RightList);
    if NativeDialog then Check(NativeDialogReturned,'actual native dialog completed before MouseUp returned');
    Check(DropCount=1,'real MouseDown/Move/Up dispatches exactly one drop');
    if ExpectBaseline then Check(SawCaptured,'BASELINE callback runs while source list remains captured')
    else Check(not SawCaptured,'drop callback starts after root capture is released');
    Check(Captured=nil,'outer MouseUp finishes with capture released');
    NormalClick;
    Log('SCENARIO callback starts another drag before returning');
    DropCount:=0;SawCaptured:=False;Reenter:=True;ReentryStarted:=False;
    BeginDrag(LeftList,RightList);EndDrag(LeftList,RightList);
    Check(ReentryStarted and (Captured<>nil) and (Captured.GetObject=RightList),
      'callback-created second drag retains its own root capture');
    EndDrag(RightList,LeftList);
    if ExpectBaseline then Check(DropCount=1,'BASELINE old cleanup erases reentrant drag state')
    else Check((DropCount=2) and not SawCaptured,'reentrant second drop survives old handler and enters without capture');
    Check(Captured=nil,'second MouseUp releases capture');
    Reenter:=False;NormalClick;
    if ExpectBaseline then Log('FILE PANE DROP BASELINE PASS') else Log('FILE PANE DROP PASS');
    Log('CHECKS '+Checks.ToString);
    Application.Terminate;CheckSynchronize;
  except on E:Exception do Error(Self,E);end;
end;

{$IFDEF MACOS}
function Running:TApplicationState;
begin Result:=TApplicationState.Running;end;
{$ENDIF}

var Root:string;Form:TProbe;
begin
  if ParamCount<1 then begin Writeln('Usage: FilePaneDropSmoke <newoutput> [--expect-baseline | --native-dialog]');Halt(2);end;
  Root:=TPath.GetFullPath(ParamStr(1));
  if TDirectory.Exists(Root) or TFile.Exists(Root) then begin Writeln('Output directory must be new');Halt(2);end;
  ExpectBaseline:=False;NativeDialog:=False;
  for var I:=2 to ParamCount do
  begin
    if ParamStr(I)='--expect-baseline' then ExpectBaseline:=True
    else if ParamStr(I)='--native-dialog' then NativeDialog:=True
    else begin Writeln('Unknown option');Halt(2);end;
  end;
  if ExpectBaseline and NativeDialog then
  begin Writeln('Native dialog mode is forbidden on baseline');Halt(2);end;
  {$IFNDEF MACOS}
  if NativeDialog then begin Writeln('Native dialog mode requires macOS');Halt(2);end;
  {$ENDIF}
  ForceDirectories(Root);
  AssignFile(Output,TPath.Combine(Root,'result.log'));Rewrite(Output);
  try
    try
      Application.Initialize;
      {$IFDEF MACOS}Application.ApplicationStateQuery:=Running;{$ENDIF}
      Form:=TProbe.Create(nil);
      try
        Application.MainForm:=Form;Form.Show;Form.Timer.Enabled:=True;Application.Run;
      finally Form.Free;end;
      if not Failed then Log('FILE PANE DROP EXIT PASS');
    except on E:Exception do begin Failed:=True;Log(E.ClassName+': '+E.Message);end;end;
  finally CloseFile(Output);end;
  if Failed then ExitCode:=1;
end.
