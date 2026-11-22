program TerminalCommandSmoke;

{$APPTYPE CONSOLE}

uses
  System.SysUtils, System.Classes,
  FMX.Forms,
  Terminal.Control;

type
  TProbeTerminal = class(TnbTerminalControl)
  public
    property OnData;
    property OnUserInput;
  end;

  TRecorder = class
  public
    Sent: string;
    UserInput: string;
    Calls: string;
    procedure RecordData(const S: string);
    procedure RecordUserInput(const S: string);
  end;

procedure TRecorder.RecordData(const S: string);
begin
  Sent := S;
  Calls := Calls + 'D';
end;

procedure TRecorder.RecordUserInput(const S: string);
begin
  UserInput := S;
  Calls := Calls + 'U';
end;

var
  Form: TForm;
  Terminal: TProbeTerminal;
  Recorder: TRecorder;
begin
  Application.Initialize;
  Form := TForm.CreateNew(nil);
  Recorder := TRecorder.Create;
  try
    Terminal := TProbeTerminal.Create(Form);
    Terminal.Parent := Form;
    Terminal.OnData := Recorder.RecordData;
    Terminal.OnUserInput := Recorder.RecordUserInput;

    Terminal.WriteCommand('echo ready');
    if (Recorder.Sent <> 'echo ready'#13) or
      (Recorder.UserInput <> Recorder.Sent) or (Recorder.Calls <> 'DU') then
      raise Exception.Create('WriteCommand callback contract failed');

    Terminal.WriteCommand('');
    if Recorder.Calls <> 'DU' then
      raise Exception.Create('Empty command emitted callbacks');

    Writeln('PASS: WriteCommand sends CR through data and user-input callbacks');
  finally
    Recorder.Free;
    Form.Free;
  end;
end.
