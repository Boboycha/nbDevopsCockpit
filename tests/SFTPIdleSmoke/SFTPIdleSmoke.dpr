program SFTPIdleSmoke;
{$APPTYPE CONSOLE}
uses System.SysUtils, System.Classes, nbSFTPClient;

type
  TProbe = class
    Count: Integer;
    Failure: string;
    procedure Connected(Sender: TObject);
    procedure Listing(Sender: TObject; const Path: string; const Entries: TSFTPEntryArray);
    procedure Failed(Sender: TObject; const Msg: string);
    procedure AwaitListing(Expected: Integer);
  end;

procedure TProbe.Connected(Sender: TObject);
begin
  TnbSFTPClient(Sender).ListDir('/fixture');
end;

procedure TProbe.Listing(Sender: TObject; const Path: string; const Entries: TSFTPEntryArray);
begin
  if Path <> '/fixture' then Failure := 'unexpected path';
  Inc(Count);
end;

procedure TProbe.Failed(Sender: TObject; const Msg: string);
begin
  Failure := Msg;
end;

procedure TProbe.AwaitListing(Expected: Integer);
begin
  var Started := TThread.GetTickCount64;
  while (Count < Expected) and (Failure = '') do
  begin
    CheckSynchronize(10);
    if TThread.GetTickCount64 - Started > 37000 then
      raise Exception.Create('listing timeout');
  end;
  if Failure <> '' then raise Exception.Create(Failure);
end;

begin
  try
    var Probe := TProbe.Create;
    var Client := TnbSFTPClient.Create(nil);
    try
      Client.Host := '127.0.0.1';
      Client.Port := ParamStr(1);
      Client.User := 'fixture';
      Client.Password := ParamStr(2);
      Client.OnConnected := Probe.Connected;
      Client.OnDirListing := Probe.Listing;
      Client.OnError := Probe.Failed;
      Client.Connect;
      Probe.AwaitListing(1);
      var Started := TThread.GetTickCount64;
      while TThread.GetTickCount64 - Started < StrToInt(ParamStr(3)) do
        CheckSynchronize(10);
      Started := TThread.GetTickCount64;
      Client.ListDir('/fixture');
      Probe.AwaitListing(2);
      var Elapsed := TThread.GetTickCount64 - Started;
      Writeln('Refresh ms: ', Elapsed);
      if (Elapsed > 5000) or (Probe.Count <> 2) then
        raise Exception.Create('slow or duplicate listing');
    finally
      Client.Free;
      Probe.Free;
    end;
  except
    on E: Exception do
    begin
      Writeln(E.Message);
      ExitCode := 1;
    end;
  end;
end.
