unit nbSFTPTransfer.Queue;

interface

uses
  System.Classes, System.SysUtils, System.Generics.Collections,
  nbSFTPClient, nbSFTPTransfer;

type
  TnbJobState = (jsWaiting, jsRunning, jsFolder, jsStopping, jsDone, jsFailed, jsCancelled);

  TnbQueueItem = class
  private
    FJob: TnbSFTPTransferJob;
    FParent: TnbQueueItem;
    FState: TnbJobState;
    FName, FError: string;
    FPercent, FChildren, FRemaining, FFailed, FCancelled: Integer;
    FActivePercentSum: Int64;
    function GetPercent: Integer;
  public
    property Name: string read FName;
    property Error: string read FError;
    property State: TnbJobState read FState;
    property Parent: TnbQueueItem read FParent;
    property Percent: Integer read GetPercent;
    function IsFolder: Boolean;
    function HasChildren: Boolean;
    function CanRetry: Boolean;
  end;

  // Mutations and callbacks run on the main thread. Only a slot owns a worker.
  TnbTransferQueue = class
  private
    FItems: TObjectList<TnbQueueItem>;
    FPending: TQueue<TnbQueueItem>;
    FSlots: TObjectList<TnbSFTPTransfer>;
    FRunning: TDictionary<TnbSFTPTransfer,TnbQueueItem>;
    FLimit, FSkipped: Integer;
    FRevision: Int64;
    FClosing: Boolean;
    FOnExpanded: TNotifyEvent;
    procedure SetLimit(Value: Integer);
    function GetCount: Integer;
    function GetActiveCount: Integer;
    function GetItem(Index: Integer): TnbQueueItem;
    procedure Progress(Sender: TObject; Phase: TnbTransferPhase; Done, Total: Int64);
    procedure Completed(Sender: TObject);
    procedure Failed(Sender: TObject; const Error: string);
    procedure Finish(Slot: TnbSFTPTransfer; const Error: string);
    procedure Resolve(Item: TnbQueueItem; State: TnbJobState; const Error: string);
    procedure Enqueue(const Job: TnbSFTPTransferJob; const Name: string; Parent: TnbQueueItem);
    function Conflicts(Item: TnbQueueItem): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(const Job: TnbSFTPTransferJob; const Name: string);
    procedure StartPending;
    procedure Cancel(Index: Integer);
    procedure CancelAll;
    procedure Retry(Index: Integer);
    procedure Clear;
    function Busy: Boolean;
    property OnExpanded: TNotifyEvent read FOnExpanded write FOnExpanded;
    property Limit: Integer read FLimit write SetLimit;
    property Count: Integer read GetCount;
    property ActiveCount: Integer read GetActiveCount;
    property Skipped: Integer read FSkipped;
    property Revision: Int64 read FRevision;
    property Items[Index: Integer]: TnbQueueItem read GetItem; default;
  end;

implementation

uses System.Math, System.IOUtils;

function TnbQueueItem.GetPercent: Integer;
begin
  if FChildren > 0 then
    Result := (Int64(100) * (FChildren - FRemaining - FFailed - FCancelled) +
      FActivePercentSum) div FChildren
  else
    Result := FPercent;
end;

function TnbQueueItem.HasChildren: Boolean;
begin
  Result := FChildren > 0;
end;

function TnbQueueItem.IsFolder: Boolean;
begin
  Result := FJob.IsDir;
end;

function TnbQueueItem.CanRetry: Boolean;
begin
  Result := (FChildren = 0) and (FState in [jsFailed, jsCancelled]);
end;

constructor TnbTransferQueue.Create;
begin
  inherited;
  FLimit := 4;
  FItems := TObjectList<TnbQueueItem>.Create;
  FPending := TQueue<TnbQueueItem>.Create;
  FRunning := TDictionary<TnbSFTPTransfer,TnbQueueItem>.Create;
  FSlots := TObjectList<TnbSFTPTransfer>.Create;
end;

destructor TnbTransferQueue.Destroy;
begin
  FClosing := True;
  if FSlots <> nil then
    for var Slot in FSlots do
    begin
      Slot.OnDone := nil;
      Slot.OnProgress := nil;
      Slot.OnError := nil;
      Slot.Cancel;
    end;
  FSlots.Free;
  FRunning.Free;
  FPending.Free;
  FItems.Free;
  inherited;
end;

function TnbTransferQueue.GetCount: Integer;
begin
  Result := FItems.Count;
end;

function TnbTransferQueue.GetItem(Index: Integer): TnbQueueItem;
begin
  Result := FItems[Index];
end;

function TnbTransferQueue.GetActiveCount: Integer;
begin
  Result := FRunning.Count;
end;

function TnbTransferQueue.Busy: Boolean;
begin
  Result := (ActiveCount > 0) or (FPending.Count > 0);
end;

procedure TnbTransferQueue.Clear;
begin
  if Busy then Exit;
  FItems.Clear;
  FSkipped := 0;
  Inc(FRevision);
end;

procedure TnbTransferQueue.SetLimit(Value: Integer);
begin
  FLimit := EnsureRange(Value, 1, 8);
  StartPending;
end;

procedure TnbTransferQueue.Enqueue(const Job: TnbSFTPTransferJob;
  const Name: string; Parent: TnbQueueItem);
begin
  var Item := TnbQueueItem.Create;
  Item.FJob := Job;
  Item.FName := Name;
  Item.FParent := Parent;
  FItems.Add(Item);
  FPending.Enqueue(Item);
  Inc(FRevision);
end;

procedure TnbTransferQueue.Add(const Job: TnbSFTPTransferJob; const Name: string);
begin
  if Job.SourcePath.IsEmpty or Job.TargetPath.IsEmpty then
    raise EArgumentException.Create('Empty transfer path');
  if Job.SourceIsLocal = Job.TargetIsLocal then
  begin
    if Job.SourceIsLocal then
    begin
      var Src := TPath.GetFullPath(Job.SourcePath);
      var Dst := TPath.GetFullPath(Job.TargetPath);
      if SameText(Src,Dst) or (Job.IsDir and Dst.StartsWith(IncludeTrailingPathDelimiter(Src),True)) then
        raise EArgumentException.Create('Source and target overlap');
    end
    else if SameText(Job.SourceInfo.Host,Job.TargetInfo.Host) and
      SameText(Job.SourceInfo.Port,Job.TargetInfo.Port) and
      SameText(Job.SourceInfo.User,Job.TargetInfo.User) and
      (SameText(Job.SourcePath,Job.TargetPath) or
       (Job.IsDir and Job.TargetPath.StartsWith(Job.SourcePath + '/'))) then
      raise EArgumentException.Create('Source and target overlap');
  end;
  Enqueue(Job,Name,nil);
end;

function TnbTransferQueue.Conflicts(Item: TnbQueueItem): Boolean;
begin
  for var Other in FRunning.Values do
    if (Other.FJob.TargetIsLocal = Item.FJob.TargetIsLocal) and
      SameText(Other.FJob.TargetInfo.Host, Item.FJob.TargetInfo.Host) and
      SameText(Other.FJob.TargetPath, Item.FJob.TargetPath) then Exit(True);
  Result := False;
end;

procedure TnbTransferQueue.StartPending;
begin
  if FClosing then Exit;
  var Attempts := FPending.Count;
  while (Attempts > 0) and (ActiveCount < FLimit) do
  begin
    Dec(Attempts);
    var Item := FPending.Dequeue;
    if Item.State <> jsWaiting then Continue;
    if Conflicts(Item) then
    begin
      FPending.Enqueue(Item);
      Continue;
    end;
    var Slot: TnbSFTPTransfer := nil;
    for var Candidate in FSlots do
      if not FRunning.ContainsKey(Candidate) then
      begin
        Slot := Candidate;
        Break;
      end;
    if Slot = nil then
    begin
      Slot := TnbSFTPTransfer.Create(nil);
      FSlots.Add(Slot);
      Slot.OnDone := Completed;
      Slot.OnError := Failed;
      Slot.OnProgress := Progress;
    end;
    Item.FState := jsRunning;
    FRunning.Add(Slot,Item);
    Inc(FRevision);
    try
      Slot.StartQueuedItem(Item.FJob);
    except
      on E: Exception do
      begin
        FRunning.Remove(Slot);
        Resolve(Item, jsFailed, E.Message);
      end;
    end;
  end;
end;

procedure TnbTransferQueue.Progress(Sender: TObject; Phase: TnbTransferPhase; Done, Total: Int64);
begin
  var Item: TnbQueueItem;
  if (Total <= 0) or not FRunning.TryGetValue(TnbSFTPTransfer(Sender),Item) then Exit;
  var P := EnsureRange(Round(Done / Total * 100),0,99);
  if Item.FPercent <> P then
  begin
    if Item.Parent <> nil then Inc(Item.Parent.FActivePercentSum, P - Item.FPercent);
    Item.FPercent := P;
    Inc(FRevision);
  end;
end;

procedure TnbTransferQueue.Resolve(Item: TnbQueueItem; State: TnbJobState; const Error: string);
begin
  // Once resolved, the child contributes via the completion counters only.
  if Item.Parent <> nil then Dec(Item.Parent.FActivePercentSum, Item.FPercent);
  Item.FState := State;
  Item.FError := Error;
  if State = jsDone then Item.FPercent := 100;
  if not Item.CanRetry then
  begin
    Item.FJob.SourceInfo := Default(TnbSFTPConnectionInfo);
    Item.FJob.TargetInfo := Default(TnbSFTPConnectionInfo);
  end;
  Inc(FRevision);
  var Parent := Item.Parent;
  if Parent = nil then Exit;
  Dec(Parent.FRemaining);
  if State = jsFailed then Inc(Parent.FFailed);
  if State = jsCancelled then Inc(Parent.FCancelled);
  if Parent.FRemaining = 0 then
    if Parent.FFailed > 0 then Resolve(Parent,jsFailed,'')
    else if Parent.FCancelled > 0 then Resolve(Parent,jsCancelled,'')
    else Resolve(Parent,jsDone,'');
end;

procedure TnbTransferQueue.Completed(Sender: TObject);
begin
  Finish(TnbSFTPTransfer(Sender),'');
end;

procedure TnbTransferQueue.Failed(Sender: TObject; const Error: string);
begin
  Finish(TnbSFTPTransfer(Sender), Error);
end;

procedure TnbTransferQueue.Finish(Slot: TnbSFTPTransfer; const Error: string);
begin
  var Expanded := False;
  var Item := FRunning[Slot];
  FRunning.Remove(Slot);
  Inc(FSkipped,Slot.LastSkippedSpecialFileCount);
  if (Item.State = jsStopping) and ((Error <> '') or Item.IsFolder) then
    Resolve(Item,jsCancelled,'')
  else if Error <> '' then
    Resolve(Item,jsFailed,Error)
  else if Item.IsFolder and (Length(Slot.PreparedFiles) > 0) then
  begin
    Expanded := True;
    Item.FState := jsFolder;
    Item.FChildren := Length(Slot.PreparedFiles);
    Item.FRemaining := Item.FChildren;
    for var FileItem in Slot.PreparedFiles do
    begin
      var Job := Item.FJob;
      Job.SourcePath := FileItem.SrcPath;
      Job.TargetPath := FileItem.DstPath;
      Job.IsDir := False;
      var Relative := FileItem.SrcPath.Substring(Item.FJob.SourcePath.Length + 1);
      {$IFDEF MSWINDOWS}
      if Job.SourceIsLocal then Relative := Relative.Replace('\','/');
      {$ENDIF}
      Enqueue(Job,Item.Name + '/' + Relative,Item);
    end;
    Item.FJob.SourceInfo := Default(TnbSFTPConnectionInfo);
    Item.FJob.TargetInfo := Default(TnbSFTPConnectionInfo);
  end
  else Resolve(Item,jsDone,'');
  StartPending;
  if Expanded and Assigned(FOnExpanded) then FOnExpanded(Self);
end;

procedure TnbTransferQueue.Cancel(Index: Integer);
begin
  if (Index < 0) or (Index >= Count) then Exit;
  var Item := Items[Index];
  case Item.State of
    jsWaiting: Resolve(Item,jsCancelled,'');
    jsRunning:
      for var Pair in FRunning do
        if Pair.Value = Item then
        begin
          Item.FState := jsStopping;
          Pair.Key.Cancel;
          Inc(FRevision);
          Break;
        end;
    jsFolder:
      for var I := Index+1 to Count-1 do
        if Items[I].Parent = Item then Cancel(I);
  end;
end;

procedure TnbTransferQueue.CancelAll;
begin
  FPending.Clear;
  for var I := 0 to Count-1 do
    if Items[I].State in [jsWaiting,jsRunning] then Cancel(I);
end;

procedure TnbTransferQueue.Retry(Index: Integer);
begin
  if (Index < 0) or (Index >= Count) then Exit;
  var Item := Items[Index];
  if not Item.CanRetry then Exit;
  var Parent := Item.Parent;
  if Parent <> nil then
  begin
    if Item.State = jsFailed then Dec(Parent.FFailed) else Dec(Parent.FCancelled);
    Inc(Parent.FRemaining);
    Parent.FState := jsFolder;
  end;
  Item.FPercent := 0;
  Item.FError := '';
  Item.FState := jsWaiting;
  FPending.Enqueue(Item);
  Inc(FRevision);
end;

end.
