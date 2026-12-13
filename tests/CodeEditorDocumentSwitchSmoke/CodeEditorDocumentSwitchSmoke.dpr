program CodeEditorDocumentSwitchSmoke;
uses System.Math,System.SysUtils,System.Classes,System.Types,System.UITypes,
 FMX.Types,FMX.Forms,FMX.Controls,FMX.Layouts,FMX.StdCtrls,
 nbCodeEditor,nbTextDocument
{$IFDEF MACOS},FMX.Platform.Mac,Macapi.AppKit,Macapi.CocoaTypes,Macapi.Foundation{$ENDIF};
type TProbe=class(TForm)
public
 Editor:TnbCodeEditor;Document:TnbTextDocument;Button:TButton;Timer:TTimer;
 Phase,Loads:Integer;Bodies:array[0..2]of string;
 constructor Create(AOwner:TComponent);override;
 procedure LoadNext(Sender:TObject);
 procedure Tick(Sender:TObject);
 procedure Error(Sender:TObject;E:Exception);
end;
var Output:TextFile;
procedure Log(const S:string);begin Writeln(Output,S);Flush(Output);end;
constructor TProbe.Create(AOwner:TComponent);
var I:Integer;Book:TStyleBook;
begin
 inherited CreateNew(AOwner);Application.OnException:=Error;SetBounds(100,100,900,600);
 if (ParamCount>1) and FileExists(ParamStr(2)) then begin Book:=TStyleBook.Create(Self);StyleBook:=Book;Book.LoadFromFile(ParamStr(2));end;
 Button:=TButton.Create(Self);Button.Parent:=Self;Button.Align:=TAlignLayout.Top;Button.Height:=36;Button.Text:='Next document';Button.OnClick:=LoadNext;
 Document:=TnbTextDocument.Create(Self);Document.ReadOnly:=True;Document.LanguageId:='shell';
 Editor:=TnbCodeEditor.Create(Self);Editor.Parent:=Self;Editor.Align:=TAlignLayout.Client;Editor.Document:=Document;Editor.WordWrap:=False;
 Bodies[0]:='#!/bin/bash'+#10;for I:=1 to 200 do Bodies[0]:=Bodies[0]+'echo line '+IntToStr(I)+#10;
 Bodies[0]:=Bodies[0].Substring(0,Length(Bodies[0])-1);
 Bodies[1]:='echo short';Bodies[2]:='';Document.LoadText(Bodies[0]);
 Timer:=TTimer.Create(Self);Timer.Interval:=400;Timer.OnTimer:=Tick;
end;
procedure TProbe.LoadNext(Sender:TObject);
begin
 Inc(Loads);Document.LoadText(Bodies[Loads mod 3]);
 if Editor.Text.Replace(#13#10,#10).Replace(#13,#10)<>Document.Text then raise Exception.Create('Editor text differs from document');
 if Document.Modified then raise Exception.Create('Loading a document made it dirty');
 if not Editor.ReadOnly or not Document.ReadOnly then raise Exception.Create('ReadOnly changed');
 Log('LOAD '+IntToStr(Loads)+' length='+IntToStr(Length(Document.Text)));
end;
procedure TProbe.Error(Sender:TObject;E:Exception);
begin Log(E.ClassName+': '+E.Message);Halt(1);end;
procedure TProbe.Tick(Sender:TObject);
{$IFDEF MACOS}var W:NSWindow;Point:TPointF;Event:NSEvent;Kind:Integer;{$ENDIF}
begin
 Timer.Enabled:=False;
 try
 if Phase=9 then begin
  if Loads<>9 then raise Exception.Create('Native clicks did not reach load action');
  Document.ReadOnly:=False;
  Editor.WordWrap:=True;
  Document.LoadText('#!/usr/bin/env bash'+#10#10+'echo test'+#10+'df -hP');
  Editor.SetFocus;
  Editor.SelectAll;
 end else if Phase=10 then begin
  if Editor.SelText<>Editor.Text then raise Exception.Create('SelectAll mismatch');
  Editor.SelLength:=0;Editor.SelStart:=5;Editor.SelLength:=18;
 end else if Phase=11 then begin
  Editor.SelectAll;
 end else if Phase=12 then begin
  Editor.DeleteSelection;
 end else if Phase=13 then begin
  if Editor.Text<>'' then raise Exception.Create('DeleteSelection failed');
  Document.LoadText(Bodies[0]);Editor.SelectAll;
 end else if Phase=14 then begin
  Document.LoadText(Bodies[1]);
 end else if Phase=15 then begin
  if Editor.Text<>Bodies[1] then raise Exception.Create('Selected document replacement failed');
  Log('MULTILINE SELECTION PASS');
  Log('DOCUMENT SWITCH PASS');Halt(0);
 end;
 if Phase>=9 then begin Inc(Phase);Timer.Enabled:=True;Exit;
 end;
 // Include an old selection while replacing the full document.
 if Editor.Text<>'' then begin Editor.SelStart:=0;Editor.SelLength:=Min(8,Length(Editor.Text));end;
{$IFDEF MACOS}
 W:=WindowHandleToPlatform(Handle).Wnd;Point:=ScreenToClient(Button.LocalToScreen(PointF(Button.Width/2,Button.Height/2)));
 for Kind:=NSLeftMouseDown to NSLeftMouseUp do begin
  Event:=TNSEvent.Wrap(TNSEvent.OCClass.mouseEventWithType(Kind,NSMakePoint(Point.X,TNSView.Wrap(W.contentView).bounds.size.height-Point.Y),0,0,W.windowNumber,nil,1,1,1));
  TNSApplication.Wrap(TNSApplication.OCClass.sharedApplication).postEvent(Event,False);
 end;
{$ELSE}
 LoadNext(Button);
{$ENDIF}
 Inc(Phase);Timer.Enabled:=True;
 except on E:Exception do Error(Self,E);end;
end;
{$IFDEF MACOS}function Running:TApplicationState;begin Result:=TApplicationState.Running;end;{$ENDIF}
var Form:TProbe;
begin AssignFile(Output,ParamStr(1));Rewrite(Output);Application.Initialize;
{$IFDEF MACOS}Application.ApplicationStateQuery:=Running;{$ENDIF}
 try Form:=TProbe.Create(nil);Application.MainForm:=Form;Form.Show;Application.Run;
 except on E:Exception do begin Log(E.ClassName+': '+E.Message);Halt(1);end;end;end.
