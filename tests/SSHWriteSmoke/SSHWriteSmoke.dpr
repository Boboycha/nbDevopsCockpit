program SSHWriteSmoke;

{$APPTYPE CONSOLE}

uses
  System.SysUtils, System.Classes, ModernSSHClient, nbSSH.LibSSH2;

type
  TWriteWorker = class(TSSHWorkerThread)
  protected
    procedure Execute; override;
    procedure DoTerminate; override;
  public
    procedure Pump;
  end;
  TWriteMode = (wmZero, wmAgain, wmPartial, wmSlow, wmStop, wmError);

var
  Worker: TWriteWorker;
  Mode: TWriteMode;
  Calls: Integer;
  PreviousBuffer: PAnsiChar;
  PreviousLength: NativeUInt;
  Sent: AnsiString;

procedure Check(Condition: Boolean; const MessageText: string);
begin
  if not Condition then
    raise Exception.Create(MessageText);
end;

procedure TWriteWorker.Execute;
begin
  // Offline fixture: never establish a socket or SSH session.
end;

procedure TWriteWorker.DoTerminate;
begin
  // This worker is owned by the fixture, not the client's lifecycle.
end;

procedure TWriteWorker.Pump;
begin
  ProcessOutgoing;
end;

function FakeWrite(Channel: nbSSH.LibSSH2.PLIBSSH2_CHANNEL;
  StreamId: Integer; Buffer: PAnsiChar; BufferLength: NativeUInt): NativeInt; cdecl;
var
  Chunk: AnsiString;
begin
  Inc(Calls);
  Check(Calls <= 100, 'Write loop did not stop or yield within the attempt guard');
  case Mode of
    wmZero: Result := 0;
    wmAgain: Result := LIBSSH2_ERROR_EAGAIN;
    wmSlow:
      begin
        Sleep(20);
        Result := 1;
      end;
    wmStop:
      begin
        Worker.RequestStop;
        Result := 0;
      end;
    wmError: Result := -1;
  else
    begin
      if Calls = 2 then
      begin
        PreviousBuffer := Buffer;
        PreviousLength := BufferLength;
        Exit(LIBSSH2_ERROR_EAGAIN);
      end;
      if Calls = 3 then
      begin
        Check(Buffer = PreviousBuffer, 'EAGAIN changed retry buffer');
        Check(BufferLength = PreviousLength, 'EAGAIN changed retry length');
        Exit(0);
      end;
      if Calls = 4 then
      begin
        Check(Buffer = PreviousBuffer, 'Zero write changed retry buffer');
        Check(BufferLength = PreviousLength, 'Zero write changed retry length');
      end;
      Result := BufferLength;
      if Result > 2 then Result := 2;
      SetString(Chunk, Buffer, Result);
      Sent := Sent + Chunk;
    end;
  end;
end;

procedure RunCase(AMode: TWriteMode);
var
  Client: TnbSSHClient;
  Command: TSSHCommand;
  StartedAt, Elapsed: UInt64;
begin
  Mode := AMode;
  Calls := 0;
  Sent := '';
  Client := TnbSSHClient.Create(nil);
  Worker := TWriteWorker.Create(Client);
  try
    Client.ConnectionTimeoutMs := 30;
    if Mode = wmPartial then Client.ConnectionTimeoutMs := 1000;
    Command := Default(TSSHCommand);
    Command.Kind := sckWrite;
    Command.StrPayload := 'abcdef';
    Worker.EnqueueCommand(Command);
    StartedAt := TThread.GetTickCount64;
    Worker.Pump;
    Elapsed := TThread.GetTickCount64 - StartedAt;
    Check(Elapsed < 1000, 'Write/stop took too long');
    case Mode of
      wmZero, wmAgain:
        begin
          Check(Client.ErrorMessage = 'SSH write timed out', 'Missing timeout');
          Check((Calls > 0) and (Calls < 20), 'No-progress writes busy-looped');
          Check(Elapsed >= 30, 'Timeout fired before deadline');
        end;
      wmSlow:
        begin
          Check(Client.ErrorMessage = 'SSH write timed out', 'Partial progress bypassed deadline');
          Check(Calls < 6, 'Slow write ignored deadline');
        end;
      wmPartial:
        begin
          Check(Sent = 'abcdef', 'Partial writes lost or duplicated bytes');
          Check(Calls = 5, 'Unexpected partial/retry call count');
          Check(Client.ErrorMessage = '', 'Successful write reported error');
        end;
      wmStop:
        begin
          Check(Calls = 1, 'Stop allowed another write');
          Check(Client.ErrorMessage = '', 'Stop reported error');
        end;
      wmError: Check(Pos('Write error:', Client.ErrorMessage) = 1, 'Write error lost');
    end;
    Writeln('PASS mode ', Ord(Mode), ', calls=', Calls, ', elapsed=', Elapsed, ' ms');
  finally
    Worker.Free;
    Worker := nil;
    Client.Free;
  end;
end;

var
  SavedWrite: Tlibssh2_channel_write_ex;
  TestMode: TWriteMode;
begin
  SavedWrite := ssh2_channel_write_ex;
  ssh2_channel_write_ex := FakeWrite;
  try
    for TestMode := Low(TWriteMode) to High(TWriteMode) do RunCase(TestMode);
    Writeln('SSHWriteSmoke: PASS');
  finally
    ssh2_channel_write_ex := SavedWrite;
  end;
end.
