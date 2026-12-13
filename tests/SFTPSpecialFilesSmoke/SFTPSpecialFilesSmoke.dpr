program SFTPSpecialFilesSmoke;
{$APPTYPE CONSOLE}
{$IFDEF BASELINE}{$DEFINE SPECIAL_FILES_BASELINE}{$ENDIF}

uses
  System.SysUtils, System.Classes, System.IOUtils,
  nbSFTPClient, nbSFTPTransfer
  {$IFDEF POSIX}, Posix.SysStat{$ENDIF};

const
  TypeMask = $F000;
  SocketType = $C000;
  FifoType = $1000;
  CopyTimeoutMs = 60000;

type
  ESmokeFailure = class(Exception);
  TProbe = class
  private
    Transfer: TnbSFTPTransfer;
    Client: TnbSFTPClient;
    Completed: Integer;
    Errors: Integer;
    Deadline: UInt64;
    procedure Done(Sender: TObject);
    procedure Failed(Sender: TObject; const Message: string);
    procedure Drain;
    procedure CheckRemoteTypes(const Source: string);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Run(const Root, Source: string; Remote: Boolean);
  end;

var Output: TextFile; Checks: Integer;

procedure Log(const S: string);
begin Writeln(Output,S);Flush(Output);end;

procedure Check(Value: Boolean; const Message: string);
begin
  if not Value then raise ESmokeFailure.Create('FAIL '+Message);
  Inc(Checks);Log('PASS '+Message);
end;

procedure Pump;
begin CheckSynchronize(10);Sleep(1);end;

constructor TProbe.Create;
begin
  inherited;
  Transfer:=TnbSFTPTransfer.Create(nil);
  Client:=TnbSFTPClient.Create(nil);
  Transfer.OnDone:=Done;Transfer.OnError:=Failed;
end;

procedure TProbe.Done(Sender: TObject);
begin Inc(Completed);end;

procedure TProbe.Failed(Sender: TObject; const Message: string);
begin
  // Do not log arbitrary transport error text or connection parameters.
  Inc(Errors);Log('TRANSFER ERROR callback received');
end;

procedure TProbe.Drain;
var Started: UInt64;
begin
  if Transfer=nil then Exit;
  Transfer.ClearQueue;
  if Transfer.Busy then Transfer.Cancel;
  Started:=TThread.GetTickCount64;
  while Transfer.Busy do
  begin
    if TThread.GetTickCount64-Started>15000 then
    begin
      Log('FAIL worker did not drain after cancellation; aborting fixture before owner destruction');
      Halt(2);
    end;
    Pump;
  end;
  CheckSynchronize(0);
end;

destructor TProbe.Destroy;
begin
  Drain;
  Transfer.Free;
  Client.Free;
  inherited;
end;

procedure TProbe.CheckRemoteTypes(const Source: string);
var Info: TnbSFTPConnectionInfo; Session: TnbSFTPRawSession;
  SocketFound,FifoFound,SocketTyped,FifoTyped:Boolean;
begin
  Client.ExportConnectionInfo(Info);
  try
    Session:=TnbSFTPRawSession.Create(Info,
      function:Boolean begin Result:=TThread.GetTickCount64>=Deadline;end);
    try
      Session.Connect;
      SocketFound:=False;FifoFound:=False;SocketTyped:=False;FifoTyped:=False;
      for var Entry in Session.ListDir(Source) do
      begin
        if Entry.Name='pg-tuning' then
        begin SocketFound:=True;SocketTyped:=(Entry.Permissions and TypeMask)=SocketType;end;
        if Entry.Name='queue.pipe' then
        begin FifoFound:=True;FifoTyped:=(Entry.Permissions and TypeMask)=FifoType;end;
      end;
      {$IFNDEF SPECIAL_FILES_BASELINE}
      Check(SocketFound and FifoFound,'raw remote listing includes the real socket and FIFO');
      Check(SocketTyped and FifoTyped,'raw remote listing preserves socket/FIFO permission type bits');
      {$ELSE}
      Check(SocketFound and not FifoFound,'baseline source has socket and no FIFO (blocking open forbidden)');
      Log('BASELINE raw socket permission type valid='+BoolToStr(SocketTyped,True));
      {$ENDIF}
    finally Session.Free;end;
  finally
    Info.Password:='';Info.Passphrase:='';Info.KeyData:='';Info.PubKeyData:='';
  end;
end;

procedure CheckLocalTypes(const Source: string);
{$IFDEF POSIX}
var Attributes: _stat; Name: UTF8String;
{$ENDIF}
begin
  {$IFDEF POSIX}
  Name:=UTF8String(TPath.Combine(Source,'pg-tuning'));
  Check((lstat(MarshaledAString(Name),Attributes)=0) and
    ((Attributes.st_mode and TypeMask)=SocketType),'local source entry is a genuine Unix socket');
  Name:=UTF8String(TPath.Combine(Source,'queue.pipe'));
  {$IFNDEF SPECIAL_FILES_BASELINE}
  Check((lstat(MarshaledAString(Name),Attributes)=0) and
    ((Attributes.st_mode and TypeMask)=FifoType),'local source entry is a genuine FIFO');
  {$ELSE}
  Check(lstat(MarshaledAString(Name),Attributes)<>0,
    'baseline source has no FIFO (blocking open forbidden)');
  {$ENDIF}
  {$ELSE}
  raise Exception.Create('Local special-file mode requires POSIX; use remote mode on Windows');
  {$ENDIF}
end;

procedure CheckBytes(const Path: string; const Expected: TBytes;
  const Message: string);
var Actual: TBytes;
begin
  Check(TFile.Exists(Path),Message+' exists');
  Actual:=TFile.ReadAllBytes(Path);
  Check((Length(Actual)=Length(Expected)) and
    CompareMem(@Actual[0],@Expected[0],Length(Expected)),Message+' exact bytes');
end;

procedure TProbe.Run(const Root, Source: string; Remote: Boolean);
var Target,LocalSource:string; BinaryBytes,TextBytes,TextPrefix:TBytes;
begin
  Target:=TPath.Combine(Root,'copy');
  Deadline:=TThread.GetTickCount64+CopyTimeoutMs;
  if Remote then
  begin
    Client.Host:=ParamStr(3);Client.User:=ParamStr(4);Client.Port:='22';
    Client.SetPrivateKeyFromString(AnsiString(TFile.ReadAllText(ParamStr(5),TEncoding.UTF8)));
    CheckRemoteTypes(Source);
    Transfer.StartDownload(Client,Source,Target,True);
  end
  else
  begin
    LocalSource:=ExcludeTrailingPathDelimiter(TPath.GetFullPath(Source));
    Check(not SameText(LocalSource,Root) and
      not IncludeTrailingPathDelimiter(Target).StartsWith(IncludeTrailingPathDelimiter(LocalSource),True) and
      not IncludeTrailingPathDelimiter(LocalSource).StartsWith(IncludeTrailingPathDelimiter(Target),True),
      'local source and target roots are distinct and non-nested');
    CheckLocalTypes(LocalSource);
    Transfer.StartLocalCopy(LocalSource,Target,True);
  end;
  while Transfer.Busy or ((Completed=0) and (Errors=0)) do
  begin
    if TThread.GetTickCount64>=Deadline then raise Exception.Create('folder copy deadline exceeded');
    Pump;
  end;
  CheckSynchronize(0);
  {$IFDEF SPECIAL_FILES_BASELINE}
  Check((Errors>0) and (Completed=0),'baseline genuine special-file copy fails instead of succeeding');
  {$ELSE}
  Check((Errors=0) and (Completed=1),'folder copy completes exactly once without error');
  Check(Transfer.LastSkippedSpecialFileCount=2,'completed transfer reports exactly two skipped special entries');
  SetLength(BinaryBytes,131089);
  for var I:=0 to High(BinaryBytes) do BinaryBytes[I]:=Byte((I*37+11) mod 256);
  TextPrefix:=TEncoding.ASCII.GetBytes('synthetic nested contents'#0);
  SetLength(TextBytes,28*131);
  for var I:=0 to 130 do
  begin
    Move(TextPrefix[0],TextBytes[I*28],Length(TextPrefix));
    TextBytes[I*28+26]:=$FF;TextBytes[I*28+27]:=10;
  end;
  CheckBytes(TPath.Combine(Target,'root.bin'),BinaryBytes,'copied regular file');
  CheckBytes(TPath.Combine(TPath.Combine(Target,'nested'),'data.bin'),TextBytes,'copied nested binary file');
  Check(Length(TDirectory.GetFiles(Target,'*',TSearchOption.soAllDirectories))=2,
    'destination contains exactly the two regular files');
  // Enumerate names rather than Exists: socket/FIFO existence predicates vary.
  for var Entry in TDirectory.GetFileSystemEntries(Target) do
    Check((TPath.GetFileName(Entry)<>'pg-tuning') and
      (TPath.GetFileName(Entry)<>'queue.pipe'),'no special entry recreated in destination');
  {$ENDIF}
end;

var Root,Source:string; Probe:TProbe;
begin
  if not (ParamCount in [2,5]) then
  begin Writeln('Usage: SFTPSpecialFilesSmoke <newoutput> <sourcepath> [host user keyfile]');Halt(2);end;
  Root:=ExcludeTrailingPathDelimiter(TPath.GetFullPath(ParamStr(1)));Source:=ParamStr(2);
  if TDirectory.Exists(Root) or TFile.Exists(Root) then begin Writeln('Output directory must be new');Halt(2);end;
  ForceDirectories(Root);AssignFile(Output,TPath.Combine(Root,'result.log'));Rewrite(Output);
  try
    try
      Probe:=TProbe.Create;
      try Probe.Run(Root,Source,ParamCount=5);finally Probe.Free;end;
      {$IFDEF SPECIAL_FILES_BASELINE}
      Log('SFTP SPECIAL FILES BASELINE PASS');
      {$ELSE}
      Log('SFTP SPECIAL FILES PASS');
      {$ENDIF}
      Log('CHECKS '+Checks.ToString);Log('SFTP SPECIAL FILES EXIT PASS');
    except on E:Exception do
    begin
      // Exception messages from transport can include private connection data.
      if E is ESmokeFailure then Log(E.Message)
      else Log('FAIL exception class '+E.ClassName);
      ExitCode:=1;
    end;end;
  finally CloseFile(Output);end;
end.
