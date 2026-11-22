program TerminalReconnectSmoke;
{$APPTYPE CONSOLE}
uses System.SysUtils, System.Classes, System.UITypes, FMX.Forms,
  Terminal.Control, Terminal.Input, Terminal.Types, ModernSSHClient;
procedure Check(Value: Boolean; const Msg: string);
begin
  if not Value then raise Exception.Create(Msg);
end;
var
  Form: TForm;
  Terminal: TnbTerminalControl;
  Client: TnbSSHClient;
  I: Integer;
begin
  Application.Initialize;
  Form := TForm.CreateNew(nil);
  try
    Terminal := TnbTerminalControl.Create(Form);
    Terminal.Parent := Form;
    Terminal.SetBounds(0, 0, 800, 400);
    Client := TnbSSHClient.Create(Form);
    Terminal.SSHClient := Client;
    Client.OnStatusChange(Client, ssConnected);
    Terminal.Buffer.MaxScrollback := 5;
    for I := 1 to 10 do
    begin
      Terminal.WriteText('history');
      Terminal.WriteText(#27'[?1049h'+#27'[?1003h'+#27'[?1006h'+
        #27'[?1h'+#27'[?2004h'+#27'[?6h'+#27'[4h'+#27'[?7l'+#27'[?25l');
      Check(Terminal.Buffer.IsAlternateBuffer, 'alternate setup');
      Check(Terminal.Buffer.MouseModes <> [], 'mouse setup');
      Terminal.WriteText(#27'[?1003'); // incomplete sequence in the old PTY
      Client.OnStatusChange(Client, ssConnected);
      Check(not Terminal.Buffer.IsAlternateBuffer, 'main screen restored');
      Check(Terminal.Buffer.MouseModes = [], 'mouse reset');
      Check(not Terminal.Buffer.AppCursorKeys, 'cursor keys reset');
      Check(not Terminal.Buffer.BracketedPaste, 'paste reset');
      Check(not Terminal.Buffer.InsertMode, 'insert reset');
      Check(not Terminal.Buffer.OriginMode, 'origin reset');
      Check(Terminal.Buffer.AutoWrapMode, 'wrap reset');
      Check(Terminal.Buffer.Cursor.Visible, 'cursor visible');
      Check(Terminal.Buffer.Scrollback.Count > 0, 'history preserved');
      Check(Terminal.Buffer.Scrollback.Count <= 5, 'history bounded');
      Check(Terminal.Buffer.Scrollback.Last.Cells[0].Char = 'h', 'main history preserved');
      Terminal.WriteText('h');
      Check(Terminal.Buffer.Lines[0].Cells[0].Char = 'h', 'parser reset');
      Check(Terminal.Buffer.MouseModes = [], 'partial old sequence discarded');
      Check(TTerminalInput.TranslateKey(Ord('C'), 'c', [ssCtrl], False) = #3,
        'Ctrl+C must emit ETX');
    end;
    Writeln('TERMINAL RECONNECT PASS: modes, parser, main history, bounded history, Ctrl+C; 10 sessions');
  finally
    Form.Free;
  end;
end.
