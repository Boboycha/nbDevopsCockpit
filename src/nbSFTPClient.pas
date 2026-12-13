unit nbSFTPClient;

interface

uses
  System.Classes, System.SysUtils, System.SyncObjs, System.Generics.Collections,
  blcksock, synsock;

type
  PLIBSSH2_SESSION = type Pointer;
  PLIBSSH2_SFTP = type Pointer;
  PLIBSSH2_SFTP_HANDLE = type Pointer;

  TSFTPEntry = record
    Name: string;
    IsDir: Boolean;
    Size: Int64;
    Modified: TDateTime;
    Permissions: Cardinal;
  end;

  TSFTPEntryArray = array of TSFTPEntry;

  TSFTPErrorEvent = procedure(Sender: TObject; const AMsg: string) of object;
  TSFTPDirListingEvent = procedure(Sender: TObject; const APath: string;
    const AEntries: TSFTPEntryArray) of object;
  TSFTPProgressEvent = procedure(Sender: TObject; ADone, ATotal: Int64) of object;
  TSFTPTransferDoneEvent = procedure(Sender: TObject; const APath: string) of object;

  // Only publish a completed local file. Cleanup owns the staging path alone.
  TnbSFTPLocalTarget = class
  private
    FPath, FStaging: string;
    FStream: TFileStream;
  public
    constructor Create(const APath: string);
    destructor Destroy; override;
    procedure Commit;
    property Stream: TFileStream read FStream;
  end;

  TnbSFTPClient = class;

  TSFTPCommandKind = (sckListDir, sckDownload, sckUpload, sckDelete, sckRemoveDir,
    sckMakeDir, sckCreateFile, sckRename, sckDeleteDirRecursive);

  TSFTPCommand = record
    Kind: TSFTPCommandKind;
    Path1: string;
    Path2: string;
  end;

  TnbSFTPConnectionInfo = record
    Host: string;
    Port: string;
    User: string;
    Password: string;
    Passphrase: string;
    KeyData: AnsiString;
    PubKeyData: AnsiString;
  end;

  TnbSFTPRawSession = class
  private
    FInfo: TnbSFTPConnectionInfo;
    FSocket: TTCPBlockSocket;
    FSession: PLIBSSH2_SESSION;
    FSFTP: PLIBSSH2_SFTP;
    FLastError: string;
    FCancelled: TFunc<Boolean>;
    FIsStreamingSession: Boolean;
    function GetSessionError: string;
    function GetSFTPError: string;
    function IsCancelled: Boolean;
    function WaitSocket(ATimeoutMs: Integer): Boolean;
    function WaitResult(const AFunc: TFunc<Integer>): Integer;
    function WaitResultFor(const AFunc: TFunc<Integer>;
      ATimeoutMs: Cardinal): Integer;
    function WaitPointer(const AFunc: TFunc<Pointer>): Pointer;
  public
    constructor Create(const AInfo: TnbSFTPConnectionInfo;
      const ACancelled: TFunc<Boolean> = nil;
      AIsStreamingSession: Boolean = False);
    destructor Destroy; override;

    procedure Connect;
    procedure Disconnect;
    procedure AbortDisconnect;
    function StatSize(const ARemotePath: string): Int64;
    function OpenRead(const ARemotePath: string): PLIBSSH2_SFTP_HANDLE;
    function OpenWrite(const ARemotePath: string): PLIBSSH2_SFTP_HANDLE;
    procedure CloseFile(var AHandle: PLIBSSH2_SFTP_HANDLE);
    function Read(AHandle: PLIBSSH2_SFTP_HANDLE; var ABuffer;
      ACount: NativeUInt): NativeInt;
    function Write(AHandle: PLIBSSH2_SFTP_HANDLE; const ABuffer;
      ACount: NativeUInt): NativeInt;
    procedure DeleteFile(const ARemotePath: string);
    function ListDir(const APath: string): TSFTPEntryArray;
    procedure MakeDir(const APath: string);

    property LastError: string read FLastError;
  end;

  TSFTPWorkerThread = class(TThread)
  private
    FOwner: TnbSFTPClient;
    FSocket: TTCPBlockSocket;
    FSession: PLIBSSH2_SESSION;
    FSFTP: PLIBSSH2_SFTP;
    FCommandQueue: TList<TSFTPCommand>;
    FCommandLock: TCriticalSection;
    FCurrentError: string;
    FCurrentPath: string;
    FCurrentEntries: TSFTPEntryArray;
    FCurrentDone: Int64;
    FCurrentTotal: Int64;
    procedure DoConnected;
    procedure DoDisconnected;
    procedure DoError;
    procedure DoDirListing;
    procedure DoProgress;
    procedure DoTransferDone;
    procedure DoOpDone;
    procedure EnqueueCommand(const ACmd: TSFTPCommand);
    function PopCommand(out ACmd: TSFTPCommand): Boolean;
    function GetSessionError: string;
    function GetSFTPError: string;
    function WaitSocket(ATimeoutMs: Integer): Boolean;
    function WaitResult(const AFunc: TFunc<Integer>): Integer;
    function WaitResultFor(const AFunc: TFunc<Integer>;
      ATimeoutMs: Cardinal): Integer;
    function WaitPointer(const AFunc: TFunc<Pointer>): Pointer;
    procedure CloseHandle(var AHandle: PLIBSSH2_SFTP_HANDLE);
    function ConnectSession(ANotify: Boolean = True): Boolean;
    procedure CloseSession;
    function ProbeSession: Boolean;
    procedure ProcessCommand(const ACmd: TSFTPCommand);
    procedure CmdListDir(const APath: string);
    procedure CmdDownload(const ARemotePath, ALocalPath: string);
    procedure CmdUpload(const ALocalPath, ARemotePath: string);
    procedure CmdDelete(const ARemotePath: string);
    procedure CmdRemoveDir(const ARemotePath: string);
    procedure CmdMakeDir(const ARemotePath: string);
    procedure CmdCreateFile(const ARemotePath: string);
    procedure CmdRename(const AOldPath, ANewPath: string);
    procedure CmdDeleteDirRecursive(const ARemotePath: string);
  protected
    procedure Execute; override;
  public
    constructor Create(AOwner: TnbSFTPClient);
    destructor Destroy; override;
  end;

  TnbSFTPClient = class(TComponent)
  private
    FHost: string;
    FPort: string;
    FUser: string;
    FPassword: string;
    FPassphrase: string;
    FKeyData: AnsiString;
    FPubKeyData: AnsiString;
    FWorker: TSFTPWorkerThread;
    FOnConnected: TNotifyEvent;
    FOnDisconnected: TNotifyEvent;
    FOnError: TSFTPErrorEvent;
    FOnDirListing: TSFTPDirListingEvent;
    FOnProgress: TSFTPProgressEvent;
    FOnTransferDone: TSFTPTransferDoneEvent;
    FOnOpDone: TNotifyEvent;
    procedure QueueCommand(AKind: TSFTPCommandKind; const APath1: string;
      const APath2: string = '');
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure Connect;
    procedure Disconnect;
    procedure RequestDisconnect;
    procedure SetPrivateKeyFromString(const APrivKeyPEM: AnsiString;
      const APubKey: AnsiString = '');
    procedure ClearPrivateKeyData;
    procedure ExportConnectionInfo(out AInfo: TnbSFTPConnectionInfo);

    procedure ListDir(const APath: string);
    procedure Download(const ARemotePath, ALocalPath: string);
    procedure Upload(const ALocalPath, ARemotePath: string);
    procedure Delete(const ARemotePath: string);
    procedure RemoveDir(const ARemotePath: string);
    procedure DeleteDir(const ARemotePath: string);
    procedure MakeDir(const ARemotePath: string);
    procedure CreateFile(const ARemotePath: string);
    procedure Rename(const AOldPath, ANewPath: string);

  published
    property Host: string read FHost write FHost;
    property Port: string read FPort write FPort;
    property User: string read FUser write FUser;
    property Password: string read FPassword write FPassword;
    property Passphrase: string read FPassphrase write FPassphrase;

    property OnConnected: TNotifyEvent read FOnConnected write FOnConnected;
    property OnDisconnected: TNotifyEvent read FOnDisconnected write FOnDisconnected;
    property OnError: TSFTPErrorEvent read FOnError write FOnError;
    property OnDirListing: TSFTPDirListingEvent read FOnDirListing write FOnDirListing;
    property OnProgress: TSFTPProgressEvent read FOnProgress write FOnProgress;
    property OnTransferDone: TSFTPTransferDoneEvent read FOnTransferDone write FOnTransferDone;
    property OnOpDone: TNotifyEvent read FOnOpDone write FOnOpDone;
  end;

implementation

uses
  System.DateUtils, System.IOUtils
{$IFDEF MSWINDOWS}
  , Winapi.Windows
{$ENDIF}
{$IFDEF POSIX}
  , Posix.Dlfcn, Posix.Unistd
{$ENDIF}
  ;

const
  LIBSSH2_ERROR_EAGAIN = -37;
  LIBSSH2_ERROR_SFTP_PROTOCOL = -31;
  LIBSSH2_DISCONNECT_BY_APPLICATION = 11;
  LIBSSH2_FXF_READ = $00000001;
  LIBSSH2_FXF_WRITE = $00000002;
  LIBSSH2_FXF_APPEND = $00000004;
  LIBSSH2_FXF_CREAT = $00000008;
  LIBSSH2_FXF_TRUNC = $00000010;
  LIBSSH2_FXF_EXCL = $00000020;
  LIBSSH2_SFTP_OPENFILE = 0;
  LIBSSH2_SFTP_OPENDIR = 2;
  LIBSSH2_SFTP_STAT = 0;
  LIBSSH2_SESSION_BLOCK_INBOUND = $0001;
  LIBSSH2_SESSION_BLOCK_OUTBOUND = $0002;
  LIBSSH2_SFTP_ATTR_SIZE = $00000001;
  LIBSSH2_SFTP_ATTR_PERMISSIONS = $00000004;
  LIBSSH2_SFTP_ATTR_ACMODTIME = $00000008;
  LIBSSH2_FX_EOF                = 1;
  LIBSSH2_FX_FILE_ALREADY_EXISTS = 11;
  RAW_STREAM_OPERATION_TIMEOUT_MS = 30000;
  SFTP_WORKER_OPERATION_TIMEOUT_MS = 30000;
  SFTP_IDLE_PROBE_MS = 30000;
  SFTP_BEFORE_COMMAND_PROBE_MS = 5000;
  SFTP_PROBE_TIMEOUT_MS = 2000;
  SFTP_HANDLE_CLOSE_TIMEOUT_MS = 1500;
  S_IFMT = $F000;
  S_IFDIR = $4000;

{$IFDEF MSWINDOWS}
const
  LIB_NAMES: array[0..0] of string = ('libssh2.dll');
{$ENDIF}
{$IFDEF LINUX}
const
  LIB_NAMES: array[0..2] of string = (
    'libssh2.so.1', 'libssh2.so', 'libssh2.so.1.0.1');
{$ENDIF}
{$IFDEF MACOS}
const
  LIB_NAMES: array[0..2] of string = (
    '@executable_path/libssh2.dylib', 'libssh2.dylib', 'libssh2.1.dylib');
{$ENDIF}

type
  PLIBSSH2_SFTP_ATTRIBUTES = ^TLIBSSH2_SFTP_ATTRIBUTES;
  TLIBSSH2_SFTP_ATTRIBUTES = record
{$IFDEF MSWINDOWS}
    (* Windows: unsigned long = 4 байта (LLP64) *)
    flags: Cardinal;
    filesize: UInt64;
    uid: Cardinal;
    gid: Cardinal;
    permissions: Cardinal;
    atime: Cardinal;
    mtime: Cardinal;
{$ELSE}
    (* Linux/macOS: unsigned long = 8 байт (LP64) *)
    flags: UInt64;
    filesize: UInt64;
    uid: UInt64;
    gid: UInt64;
    permissions: UInt64;
    atime: UInt64;
    mtime: UInt64;
{$ENDIF}
  end;

  Tlibssh2_init = function(flags: Integer): Integer; cdecl;
  Tlibssh2_session_init_ex = function(myalloc, myfree, myrealloc,
    abstract: Pointer): PLIBSSH2_SESSION; cdecl;
  Tlibssh2_session_free = function(session: PLIBSSH2_SESSION): Integer; cdecl;
  Tlibssh2_session_handshake = function(session: PLIBSSH2_SESSION;
    sock: NativeInt): Integer; cdecl;
  Tlibssh2_session_disconnect_ex = function(session: PLIBSSH2_SESSION;
    reason: Integer; description: PAnsiChar; lang: PAnsiChar): Integer; cdecl;
  Tlibssh2_session_last_error = function(session: PLIBSSH2_SESSION;
    errmsg: PPAnsiChar; errmsg_len: PInteger; want_buf: Integer): Integer; cdecl;
  Tlibssh2_session_last_errno = function(session: PLIBSSH2_SESSION): Integer; cdecl;
  Tlibssh2_session_set_blocking = procedure(session: PLIBSSH2_SESSION;
    blocking: Integer); cdecl;
  Tlibssh2_session_block_directions = function(
    session: PLIBSSH2_SESSION): Integer; cdecl;
  Tlibssh2_userauth_publickey_frommemory = function(session: PLIBSSH2_SESSION;
    username: PAnsiChar; username_len: NativeUInt;
    publickeydata: PAnsiChar; publickeydata_len: NativeUInt;
    privatekeydata: PAnsiChar; privatekeydata_len: NativeUInt;
    passphrase: PAnsiChar): Integer; cdecl;
  Tlibssh2_userauth_password_ex = function(session: PLIBSSH2_SESSION;
    username: PAnsiChar; username_len: Cardinal;
    password: PAnsiChar; password_len: Cardinal;
    passwd_change_cb: Pointer): Integer; cdecl;
  Tlibssh2_sftp_init = function(session: PLIBSSH2_SESSION): PLIBSSH2_SFTP; cdecl;
  Tlibssh2_sftp_shutdown = function(sftp: PLIBSSH2_SFTP): Integer; cdecl;
  Tlibssh2_sftp_last_error = function(sftp: PLIBSSH2_SFTP): Cardinal; cdecl;
  Tlibssh2_sftp_open_ex = function(sftp: PLIBSSH2_SFTP; filename: PAnsiChar;
    filename_len: Cardinal; flags: Cardinal; mode: Integer;
    open_type: Integer): PLIBSSH2_SFTP_HANDLE; cdecl;
  Tlibssh2_sftp_close_handle = function(handle: PLIBSSH2_SFTP_HANDLE): Integer; cdecl;
  Tlibssh2_sftp_readdir_ex = function(handle: PLIBSSH2_SFTP_HANDLE;
    buffer: PAnsiChar; buffer_maxlen: NativeUInt; longentry: PAnsiChar;
    longentry_maxlen: NativeUInt; attrs: PLIBSSH2_SFTP_ATTRIBUTES): Integer; cdecl;
  Tlibssh2_sftp_read = function(handle: PLIBSSH2_SFTP_HANDLE; buffer: PAnsiChar;
    buffer_maxlen: NativeUInt): NativeInt; cdecl;
  Tlibssh2_sftp_write = function(handle: PLIBSSH2_SFTP_HANDLE; buffer: PAnsiChar;
    count: NativeUInt): NativeInt; cdecl;
  Tlibssh2_sftp_stat_ex = function(sftp: PLIBSSH2_SFTP; path: PAnsiChar;
    path_len: Cardinal; stat_type: Integer;
    attrs: PLIBSSH2_SFTP_ATTRIBUTES): Integer; cdecl;
  Tlibssh2_sftp_unlink_ex = function(sftp: PLIBSSH2_SFTP; filename: PAnsiChar;
    filename_len: Cardinal): Integer; cdecl;
  Tlibssh2_sftp_rename_ex = function(sftp: PLIBSSH2_SFTP; source: PAnsiChar;
    source_len: Cardinal; dest: PAnsiChar; dest_len: Cardinal;
    flags: Integer): Integer; cdecl;
  Tlibssh2_sftp_mkdir_ex = function(sftp: PLIBSSH2_SFTP; path: PAnsiChar;
    path_len: Cardinal; mode: Integer): Integer; cdecl;
  Tlibssh2_sftp_rmdir_ex = function(sftp: PLIBSSH2_SFTP; path: PAnsiChar;
    path_len: Cardinal): Integer; cdecl;

var
  GLibHandle: NativeUInt = 0;
  GLibInited: Boolean = False;
  GLibLock: TCriticalSection;
  ssh2_init: Tlibssh2_init;
  ssh2_session_init_ex: Tlibssh2_session_init_ex;
  ssh2_session_free: Tlibssh2_session_free;
  ssh2_session_handshake: Tlibssh2_session_handshake;
  ssh2_session_disconnect_ex: Tlibssh2_session_disconnect_ex;
  ssh2_session_last_error: Tlibssh2_session_last_error;
  ssh2_session_last_errno: Tlibssh2_session_last_errno;
  ssh2_session_set_blocking: Tlibssh2_session_set_blocking;
  ssh2_session_block_directions: Tlibssh2_session_block_directions;
  ssh2_userauth_publickey_frommemory: Tlibssh2_userauth_publickey_frommemory;
  ssh2_userauth_password_ex: Tlibssh2_userauth_password_ex;
  ssh2_sftp_init: Tlibssh2_sftp_init;
  ssh2_sftp_shutdown: Tlibssh2_sftp_shutdown;
  ssh2_sftp_last_error: Tlibssh2_sftp_last_error;
  ssh2_sftp_open_ex: Tlibssh2_sftp_open_ex;
  ssh2_sftp_close_handle: Tlibssh2_sftp_close_handle;
  ssh2_sftp_readdir_ex: Tlibssh2_sftp_readdir_ex;
  ssh2_sftp_read: Tlibssh2_sftp_read;
  ssh2_sftp_write: Tlibssh2_sftp_write;
  ssh2_sftp_stat_ex: Tlibssh2_sftp_stat_ex;
  ssh2_sftp_unlink_ex: Tlibssh2_sftp_unlink_ex;
  ssh2_sftp_rename_ex: Tlibssh2_sftp_rename_ex;
  ssh2_sftp_mkdir_ex: Tlibssh2_sftp_mkdir_ex;
  ssh2_sftp_rmdir_ex: Tlibssh2_sftp_rmdir_ex;

{$IFDEF MSWINDOWS}
function PlatformLoadLib(const Name: string): NativeUInt;
begin
  Result := SafeLoadLibrary(Name);
end;

function PlatformGetProc(LibHandle: NativeUInt; const Name: AnsiString): Pointer;
begin
  Result := GetProcAddress(LibHandle, PAnsiChar(Name));
end;
{$ENDIF}

{$IFDEF POSIX}
function PlatformLoadLib(const Name: string): NativeUInt;
begin
  Result := dlopen(MarshaledAString(UTF8String(Name)), RTLD_NOW or RTLD_GLOBAL);
end;

function PlatformGetProc(LibHandle: NativeUInt; const Name: AnsiString): Pointer;
begin
  Result := dlsym(LibHandle, MarshaledAString(Name));
end;
{$ENDIF}

function ResolveProc(const Name: AnsiString): Pointer;
begin
  Result := PlatformGetProc(GLibHandle, Name);
  if Result = nil then
    raise Exception.CreateFmt('libssh2 is missing required function: %s', [string(Name)]);
end;

procedure EnsureSFTPLibLoaded;
var
  I: Integer;
begin
  if GLibInited then Exit;
  GLibLock.Enter;
  try
    if GLibInited then Exit;
    for I := Low(LIB_NAMES) to High(LIB_NAMES) do
    begin
      GLibHandle := PlatformLoadLib(LIB_NAMES[I]);
      if GLibHandle <> 0 then Break;
    end;
    if GLibHandle = 0 then
      raise Exception.Create('Unable to load libssh2');

    @ssh2_init := ResolveProc('libssh2_init');
    @ssh2_session_init_ex := ResolveProc('libssh2_session_init_ex');
    @ssh2_session_free := ResolveProc('libssh2_session_free');
    @ssh2_session_handshake := ResolveProc('libssh2_session_handshake');
    @ssh2_session_disconnect_ex := ResolveProc('libssh2_session_disconnect_ex');
    @ssh2_session_last_error := ResolveProc('libssh2_session_last_error');
    @ssh2_session_last_errno := ResolveProc('libssh2_session_last_errno');
    @ssh2_session_set_blocking := ResolveProc('libssh2_session_set_blocking');
    @ssh2_session_block_directions :=
      ResolveProc('libssh2_session_block_directions');
    @ssh2_userauth_publickey_frommemory := ResolveProc('libssh2_userauth_publickey_frommemory');
    @ssh2_userauth_password_ex := ResolveProc('libssh2_userauth_password_ex');
    @ssh2_sftp_init := ResolveProc('libssh2_sftp_init');
    @ssh2_sftp_shutdown := ResolveProc('libssh2_sftp_shutdown');
    @ssh2_sftp_last_error := ResolveProc('libssh2_sftp_last_error');
    @ssh2_sftp_open_ex := ResolveProc('libssh2_sftp_open_ex');
    @ssh2_sftp_close_handle := ResolveProc('libssh2_sftp_close_handle');
    @ssh2_sftp_readdir_ex := ResolveProc('libssh2_sftp_readdir_ex');
    @ssh2_sftp_read := ResolveProc('libssh2_sftp_read');
    @ssh2_sftp_write := ResolveProc('libssh2_sftp_write');
    @ssh2_sftp_stat_ex := ResolveProc('libssh2_sftp_stat_ex');
    @ssh2_sftp_unlink_ex := ResolveProc('libssh2_sftp_unlink_ex');
    @ssh2_sftp_rename_ex := ResolveProc('libssh2_sftp_rename_ex');
    @ssh2_sftp_mkdir_ex := ResolveProc('libssh2_sftp_mkdir_ex');
    @ssh2_sftp_rmdir_ex := ResolveProc('libssh2_sftp_rmdir_ex');
    if ssh2_init(0) <> 0 then
      raise Exception.Create('libssh2_init failed');
    GLibInited := True;
  finally
    GLibLock.Leave;
  end;
end;

function ToUtf8Ansi(const S: string): AnsiString;
var
  U: UTF8String;
begin
  // Конвертируем Unicode → UTF-8, затем копируем сырые байты без повторной
  // перекодировки через system codepage (иначе Кириллица портится на 1251/1252).
  U := UTF8String(S);
  SetLength(Result, Length(U));
  if Length(U) > 0 then
    Move(PAnsiChar(U)^, PAnsiChar(Result)^, Length(U));
end;

function RemoteJoin(const ADir, AName: string): string;
begin
  if ADir = '' then Exit(AName);
  if ADir.EndsWith('/') then
    Result := ADir + AName
  else
    Result := ADir + '/' + AName;
end;

{ TnbSFTPRawSession }

constructor TnbSFTPRawSession.Create(const AInfo: TnbSFTPConnectionInfo;
  const ACancelled: TFunc<Boolean>; AIsStreamingSession: Boolean);
begin
  inherited Create;
  FInfo := AInfo;
  FCancelled := ACancelled;
  FIsStreamingSession := AIsStreamingSession;
end;

destructor TnbSFTPRawSession.Destroy;
begin
  Disconnect;
  inherited;
end;

function TnbSFTPRawSession.GetSessionError: string;
var
  ErrMsg: PAnsiChar;
  ErrLen: Integer;
begin
  Result := '';
  ErrMsg := nil;
  ErrLen := 0;
  if (FSession <> nil) and Assigned(ssh2_session_last_error) then
    ssh2_session_last_error(FSession, @ErrMsg, @ErrLen, 0);
  if (ErrMsg <> nil) and (ErrLen > 0) then
    Result := string(UTF8String(Copy(AnsiString(ErrMsg), 1, ErrLen)));
  if Result = '' then
    Result := 'libssh2 error';
  FLastError := Result;
end;

function TnbSFTPRawSession.GetSFTPError: string;
var
  Code: Cardinal;
begin
  Result := GetSessionError;
  if (FSFTP <> nil) and Assigned(ssh2_sftp_last_error) then
  begin
    Code := ssh2_sftp_last_error(FSFTP);
    if Code <> 0 then
      Result := Format('%s (SFTP status %d)', [Result, Code]);
  end;
  FLastError := Result;
end;

function TnbSFTPRawSession.IsCancelled: Boolean;
begin
  Result := Assigned(FCancelled) and FCancelled();
end;

function TnbSFTPRawSession.WaitSocket(ATimeoutMs: Integer): Boolean;
var
  Directions: Integer;
  ReadSet, WriteSet: TFDSet;
  ReadPtr, WritePtr: PFDSet;
  TimeVal: TTimeVal;
begin
  Result := False;
  if (FSocket = nil) or (FSession = nil) or
     not Assigned(ssh2_session_block_directions) then
  begin
    Sleep(10);
    Exit;
  end;

  Directions := ssh2_session_block_directions(FSession);
  ReadPtr := nil;
  WritePtr := nil;

  if (Directions and LIBSSH2_SESSION_BLOCK_INBOUND) <> 0 then
  begin
    FD_ZERO(ReadSet);
    FD_SET(FSocket.Socket, ReadSet);
    ReadPtr := @ReadSet;
  end;

  if (Directions and LIBSSH2_SESSION_BLOCK_OUTBOUND) <> 0 then
  begin
    FD_ZERO(WriteSet);
    FD_SET(FSocket.Socket, WriteSet);
    WritePtr := @WriteSet;
  end;

  if (ReadPtr = nil) and (WritePtr = nil) then
  begin
    Sleep(10);
    Exit;
  end;

  TimeVal.tv_sec := ATimeoutMs div 1000;
  TimeVal.tv_usec := (ATimeoutMs mod 1000) * 1000;
  Result := synsock.Select(FSocket.Socket + 1, ReadPtr, WritePtr, nil,
    @TimeVal) > 0;
end;

function TnbSFTPRawSession.WaitResult(const AFunc: TFunc<Integer>): Integer;
var
  Started: UInt64;
begin
  Started := TThread.GetTickCount64;
  repeat
    Result := AFunc();
    if Result <> LIBSSH2_ERROR_EAGAIN then Exit;
    if IsCancelled then
      raise EAbort.Create('SFTP operation cancelled');
    if FIsStreamingSession and
       (TThread.GetTickCount64 - Started >= RAW_STREAM_OPERATION_TIMEOUT_MS) then
      raise Exception.Create('SFTP streaming operation timed out');
    WaitSocket(1000);
  until False;
end;

function TnbSFTPRawSession.WaitResultFor(const AFunc: TFunc<Integer>;
  ATimeoutMs: Cardinal): Integer;
var
  Started: Cardinal;
begin
  Started := TThread.GetTickCount;
  repeat
    Result := AFunc();
    if Result <> LIBSSH2_ERROR_EAGAIN then Exit;
    if IsCancelled or (TThread.GetTickCount - Started >= ATimeoutMs) then Exit;
    WaitSocket(100);
  until False;
end;

function TnbSFTPRawSession.WaitPointer(const AFunc: TFunc<Pointer>): Pointer;
begin
  repeat
    Result := AFunc();
    if Result <> nil then Exit;
    if (FSession = nil) or (ssh2_session_last_errno(FSession) <> LIBSSH2_ERROR_EAGAIN) then
      Exit;
    if IsCancelled then
      raise EAbort.Create('SFTP operation cancelled');
    WaitSocket(1000);
  until False;
end;

procedure TnbSFTPRawSession.Connect;
var
  RC: Integer;
  AnsiUser, AnsiPwd, AnsiPassphrase: AnsiString;
  PassphrasePtr: PAnsiChar;
begin
  Disconnect;
  EnsureSFTPLibLoaded;

  FSocket := TTCPBlockSocket.Create;
  FSocket.ConnectionTimeout := 10000;
  FSocket.SetTimeout(10000);
  FSocket.Connect(FInfo.Host, FInfo.Port);
  if FSocket.LastError <> 0 then
  begin
    FLastError := 'TCP connect failed: ' + FSocket.LastErrorDesc;
    raise Exception.Create(FLastError);
  end;

  FSession := ssh2_session_init_ex(nil, nil, nil, nil);
  if FSession = nil then
  begin
    FLastError := 'libssh2_session_init failed';
    raise Exception.Create(FLastError);
  end;

  RC := ssh2_session_handshake(FSession, FSocket.Socket);
  if RC <> 0 then
    raise Exception.Create('SSH handshake failed: ' + GetSessionError);

  AnsiUser := AnsiString(FInfo.User);
  AnsiPassphrase := AnsiString(FInfo.Passphrase);
  if AnsiPassphrase = '' then PassphrasePtr := nil
  else PassphrasePtr := PAnsiChar(AnsiPassphrase);

  if Length(FInfo.KeyData) > 0 then
    RC := ssh2_userauth_publickey_frommemory(FSession,
      PAnsiChar(AnsiUser), Length(AnsiUser),
      PAnsiChar(FInfo.PubKeyData), Length(FInfo.PubKeyData),
      PAnsiChar(FInfo.KeyData), Length(FInfo.KeyData),
      PassphrasePtr)
  else if FInfo.Password <> '' then
  begin
    AnsiPwd := AnsiString(FInfo.Password);
    RC := ssh2_userauth_password_ex(FSession, PAnsiChar(AnsiUser),
      Length(AnsiUser), PAnsiChar(AnsiPwd), Length(AnsiPwd), nil);
  end
  else
  begin
    FLastError := 'No authentication method';
    raise Exception.Create(FLastError);
  end;

  if RC <> 0 then
    raise Exception.Create('Authentication failed: ' + GetSessionError);

  FSocket.NonBlockMode := True;
  ssh2_session_set_blocking(FSession, 0);
  FSFTP := PLIBSSH2_SFTP(WaitPointer(
    function: Pointer
    begin
      Result := ssh2_sftp_init(FSession);
    end));
  if FSFTP = nil then
    raise Exception.Create('SFTP init failed: ' + GetSessionError);
end;

procedure TnbSFTPRawSession.Disconnect;
begin
  if FIsStreamingSession then
  begin
    AbortDisconnect;
    Exit;
  end;

  if FSFTP <> nil then
  begin
    try
      WaitResultFor(
        function: Integer
        begin
          Result := ssh2_sftp_shutdown(FSFTP);
        end, 1500);
    except
    end;
    FSFTP := nil;
  end;
  if FSession <> nil then
  begin
    try
      WaitResultFor(
        function: Integer
        begin
          Result := ssh2_session_disconnect_ex(FSession,
            LIBSSH2_DISCONNECT_BY_APPLICATION, 'bye', '');
        end, 1500);
    except
    end;
    try
      WaitResultFor(
        function: Integer
        begin
          Result := ssh2_session_free(FSession);
        end, 1500);
    except
    end;
    FSession := nil;
  end;
  FreeAndNil(FSocket);
end;

procedure TnbSFTPRawSession.AbortDisconnect;
begin
  if FSocket <> nil then
  begin
    try
      FSocket.CloseSocket;
    except
    end;
    FreeAndNil(FSocket);
  end;
  FSocket := nil;
  FSFTP := nil;
  FSession := nil;
end;

function TnbSFTPRawSession.StatSize(const ARemotePath: string): Int64;
var
  PathA: AnsiString;
  Attrs: TLIBSSH2_SFTP_ATTRIBUTES;
  RC: Integer;
begin
  PathA := ToUtf8Ansi(ARemotePath);
  FillChar(Attrs, SizeOf(Attrs), 0);
  RC := WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_stat_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
        LIBSSH2_SFTP_STAT, @Attrs);
    end);
  if RC <> 0 then
    raise Exception.Create('Remote stat failed: ' + GetSFTPError);
  if (Attrs.flags and LIBSSH2_SFTP_ATTR_SIZE) = 0 then
    Result := 0
  else
    Result := Attrs.filesize;
end;

function TnbSFTPRawSession.OpenRead(
  const ARemotePath: string): PLIBSSH2_SFTP_HANDLE;
var
  PathA: AnsiString;
begin
  PathA := ToUtf8Ansi(ARemotePath);
  Result := PLIBSSH2_SFTP_HANDLE(WaitPointer(
    function: Pointer
    begin
      Result := ssh2_sftp_open_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
        LIBSSH2_FXF_READ, 0, LIBSSH2_SFTP_OPENFILE);
    end));
  if Result = nil then
    raise Exception.Create('Open source file failed: ' + GetSFTPError);
end;

function TnbSFTPRawSession.OpenWrite(
  const ARemotePath: string): PLIBSSH2_SFTP_HANDLE;
var
  PathA: AnsiString;
begin
  PathA := ToUtf8Ansi(ARemotePath);
  Result := PLIBSSH2_SFTP_HANDLE(WaitPointer(
    function: Pointer
    begin
      Result := ssh2_sftp_open_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
        LIBSSH2_FXF_WRITE or LIBSSH2_FXF_CREAT or LIBSSH2_FXF_TRUNC,
        $1A4, LIBSSH2_SFTP_OPENFILE);
    end));
  if Result = nil then
    raise Exception.Create('Open target file failed: ' + GetSFTPError);
end;

procedure TnbSFTPRawSession.CloseFile(var AHandle: PLIBSSH2_SFTP_HANDLE);
var
  Handle: PLIBSSH2_SFTP_HANDLE;
begin
  if AHandle = nil then Exit;
  if FIsStreamingSession then
  begin
    AHandle := nil;
    Exit;
  end;

  Handle := AHandle;
  try
    WaitResultFor(
      function: Integer
      begin
        Result := ssh2_sftp_close_handle(Handle);
      end, 1500);
  except
  end;
  AHandle := nil;
end;

function TnbSFTPRawSession.Read(AHandle: PLIBSSH2_SFTP_HANDLE; var ABuffer;
  ACount: NativeUInt): NativeInt;
var
  BufferPtr: PAnsiChar;
begin
  BufferPtr := PAnsiChar(@ABuffer);
  Result := WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_read(AHandle, BufferPtr, ACount);
    end);
  if Result < 0 then
    raise Exception.Create('Read source file failed: ' + GetSFTPError);
end;

function TnbSFTPRawSession.Write(AHandle: PLIBSSH2_SFTP_HANDLE;
  const ABuffer; ACount: NativeUInt): NativeInt;
var
  BufferPtr: PAnsiChar;
begin
  BufferPtr := PAnsiChar(@ABuffer);
  Result := WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_write(AHandle, BufferPtr, ACount);
    end);
  if Result < 0 then
    raise Exception.Create('Write target file failed: ' + GetSFTPError);
end;

procedure TnbSFTPRawSession.DeleteFile(const ARemotePath: string);
var
  PathA: AnsiString;
begin
  PathA := ToUtf8Ansi(ARemotePath);
  if WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_unlink_ex(FSFTP, PAnsiChar(PathA), Length(PathA));
    end) <> 0 then
    raise Exception.Create('Delete remote file failed: ' + GetSFTPError);
end;

function TnbSFTPRawSession.ListDir(const APath: string): TSFTPEntryArray;
var
  PathA, NameA: AnsiString;
  Handle: PLIBSSH2_SFTP_HANDLE;
  Buf, LongBuf: TBytes;
  Attrs: TLIBSSH2_SFTP_ATTRIBUTES;
  ReadLen: Integer;
  Entry: TSFTPEntry;
begin
  Result := nil;
  PathA := ToUtf8Ansi(APath);
  Handle := PLIBSSH2_SFTP_HANDLE(WaitPointer(
    function: Pointer
    begin
      Result := ssh2_sftp_open_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
        0, 0, LIBSSH2_SFTP_OPENDIR);
    end));
  if Handle = nil then
    raise Exception.Create('ListDir failed: ' + GetSFTPError);
  SetLength(Buf, 1024);
  SetLength(LongBuf, 2048);
  try
    while not IsCancelled do
    begin
      FillChar(Attrs, SizeOf(Attrs), 0);
      ReadLen := WaitResult(
        function: Integer
        begin
          Result := ssh2_sftp_readdir_ex(Handle, PAnsiChar(@Buf[0]), Length(Buf),
            PAnsiChar(@LongBuf[0]), Length(LongBuf), @Attrs);
        end);
      if ReadLen = 0 then Break;
      if ReadLen < 0 then
      begin
        if (ReadLen = LIBSSH2_ERROR_SFTP_PROTOCOL) and Assigned(ssh2_sftp_last_error)
          and (ssh2_sftp_last_error(FSFTP) = LIBSSH2_FX_EOF) then
          Break;
        raise Exception.Create('ListDir read failed: ' + GetSFTPError);
      end;
      SetString(NameA, PAnsiChar(@Buf[0]), ReadLen);
      if (NameA = '.') or (NameA = '..') then Continue;
      Entry := Default(TSFTPEntry);
      Entry.Name  := TEncoding.UTF8.GetString(Buf, 0, ReadLen);
      Entry.Size  := Attrs.filesize;
      if (Attrs.flags and LIBSSH2_SFTP_ATTR_PERMISSIONS) <> 0 then
        Entry.Permissions := Attrs.permissions;
      Entry.IsDir := (Entry.Permissions and S_IFMT) = S_IFDIR;
      Result := Result + [Entry];
    end;
  finally
    CloseFile(Handle);
  end;
end;

procedure TnbSFTPRawSession.MakeDir(const APath: string);
var
  PathA: AnsiString;
  R: Integer;
begin
  PathA := ToUtf8Ansi(APath);
  R := WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_mkdir_ex(FSFTP, PAnsiChar(PathA), Length(PathA), $1ED);
    end);
  if R = 0 then Exit;
  if (R = LIBSSH2_ERROR_SFTP_PROTOCOL) and Assigned(ssh2_sftp_last_error)
    and (ssh2_sftp_last_error(FSFTP) = LIBSSH2_FX_FILE_ALREADY_EXISTS) then
    Exit;
  raise Exception.Create('MakeDir failed: ' + GetSFTPError);
end;

{ TSFTPWorkerThread }

constructor TSFTPWorkerThread.Create(AOwner: TnbSFTPClient);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FOwner := AOwner;
  FCommandQueue := TList<TSFTPCommand>.Create;
  FCommandLock := TCriticalSection.Create;
end;

destructor TSFTPWorkerThread.Destroy;
begin
  FCommandLock.Free;
  FCommandQueue.Free;
  inherited;
end;

procedure TSFTPWorkerThread.EnqueueCommand(const ACmd: TSFTPCommand);
begin
  FCommandLock.Enter;
  try
    FCommandQueue.Add(ACmd);
  finally
    FCommandLock.Leave;
  end;
end;

function TSFTPWorkerThread.PopCommand(out ACmd: TSFTPCommand): Boolean;
begin
  FCommandLock.Enter;
  try
    Result := FCommandQueue.Count > 0;
    if Result then
    begin
      ACmd := FCommandQueue[0];
      FCommandQueue.Delete(0);
    end;
  finally
    FCommandLock.Leave;
  end;
end;

procedure TSFTPWorkerThread.DoConnected;
begin
  if Assigned(FOwner.FOnConnected) then FOwner.FOnConnected(FOwner);
end;

procedure TSFTPWorkerThread.DoDisconnected;
begin
  if Assigned(FOwner.FOnDisconnected) then FOwner.FOnDisconnected(FOwner);
end;

procedure TSFTPWorkerThread.DoError;
begin
  if Assigned(FOwner.FOnError) then FOwner.FOnError(FOwner, FCurrentError);
end;

procedure TSFTPWorkerThread.DoDirListing;
begin
  if Assigned(FOwner.FOnDirListing) then
    FOwner.FOnDirListing(FOwner, FCurrentPath, FCurrentEntries);
end;

procedure TSFTPWorkerThread.DoProgress;
begin
  if Assigned(FOwner.FOnProgress) then
    FOwner.FOnProgress(FOwner, FCurrentDone, FCurrentTotal);
end;

procedure TSFTPWorkerThread.DoTransferDone;
begin
  if Assigned(FOwner.FOnTransferDone) then
    FOwner.FOnTransferDone(FOwner, FCurrentPath);
end;

procedure TSFTPWorkerThread.DoOpDone;
begin
  if Assigned(FOwner.FOnOpDone) then FOwner.FOnOpDone(FOwner);
end;

function TSFTPWorkerThread.GetSessionError: string;
var
  ErrMsg: PAnsiChar;
  ErrLen: Integer;
begin
  Result := '';
  ErrMsg := nil;
  ErrLen := 0;
  if (FSession <> nil) and Assigned(ssh2_session_last_error) then
    ssh2_session_last_error(FSession, @ErrMsg, @ErrLen, 0);
  if (ErrMsg <> nil) and (ErrLen > 0) then
    Result := string(UTF8String(Copy(AnsiString(ErrMsg), 1, ErrLen)));
  if Result = '' then
    Result := 'libssh2 error';
end;

function TSFTPWorkerThread.GetSFTPError: string;
var
  Code: Cardinal;
begin
  Result := GetSessionError;
  if (FSFTP <> nil) and Assigned(ssh2_sftp_last_error) then
  begin
    Code := ssh2_sftp_last_error(FSFTP);
    if Code <> 0 then
      Result := Format('%s (SFTP status %d)', [Result, Code]);
  end;
end;

function TSFTPWorkerThread.WaitSocket(ATimeoutMs: Integer): Boolean;
var
  Directions: Integer;
  ReadSet, WriteSet: TFDSet;
  ReadPtr, WritePtr: PFDSet;
  TimeVal: TTimeVal;
begin
  Result := False;
  if (FSocket = nil) or (FSession = nil) or
    not Assigned(ssh2_session_block_directions) then
  begin
    Sleep(10);
    Exit;
  end;

  Directions := ssh2_session_block_directions(FSession);
  ReadPtr := nil;
  WritePtr := nil;

  if (Directions and LIBSSH2_SESSION_BLOCK_INBOUND) <> 0 then
  begin
    FD_ZERO(ReadSet);
    FD_SET(FSocket.Socket, ReadSet);
    ReadPtr := @ReadSet;
  end;

  if (Directions and LIBSSH2_SESSION_BLOCK_OUTBOUND) <> 0 then
  begin
    FD_ZERO(WriteSet);
    FD_SET(FSocket.Socket, WriteSet);
    WritePtr := @WriteSet;
  end;

  if (ReadPtr = nil) and (WritePtr = nil) then
  begin
    Sleep(10);
    Exit;
  end;

  TimeVal.tv_sec := ATimeoutMs div 1000;
  TimeVal.tv_usec := (ATimeoutMs mod 1000) * 1000;
  Result := synsock.Select(FSocket.Socket + 1, ReadPtr, WritePtr, nil,
    @TimeVal) > 0;
end;

function TSFTPWorkerThread.WaitResult(
  const AFunc: TFunc<Integer>): Integer;
var
  Started: UInt64;
begin
  Started := TThread.GetTickCount64;
  repeat
    Result := AFunc();
    if Result <> LIBSSH2_ERROR_EAGAIN then
      Exit;
    if Terminated then
      Exit(0);
    if TThread.GetTickCount64 - Started >=
      SFTP_WORKER_OPERATION_TIMEOUT_MS then
      raise Exception.Create('SFTP operation timed out');
    WaitSocket(1000);
  until False;
end;

function TSFTPWorkerThread.WaitResultFor(
  const AFunc: TFunc<Integer>; ATimeoutMs: Cardinal): Integer;
var
  Started: UInt64;
begin
  Started := TThread.GetTickCount64;
  repeat
    Result := AFunc();
    if Result <> LIBSSH2_ERROR_EAGAIN then
      Exit;
    if Terminated or
      (TThread.GetTickCount64 - Started >= ATimeoutMs) then
      Exit;
    WaitSocket(100);
  until False;
end;

function TSFTPWorkerThread.WaitPointer(
  const AFunc: TFunc<Pointer>): Pointer;
var
  Started: UInt64;
begin
  Started := TThread.GetTickCount64;
  repeat
    Result := AFunc();
    if Result <> nil then
      Exit;
    if (FSession = nil) or
      (ssh2_session_last_errno(FSession) <> LIBSSH2_ERROR_EAGAIN) then
      Exit;
    if Terminated then
      Exit(nil);
    if TThread.GetTickCount64 - Started >=
      SFTP_WORKER_OPERATION_TIMEOUT_MS then
      raise Exception.Create('SFTP operation timed out');
    WaitSocket(1000);
  until False;
end;

procedure TSFTPWorkerThread.CloseHandle(
  var AHandle: PLIBSSH2_SFTP_HANDLE);
var
  Handle: PLIBSSH2_SFTP_HANDLE;
begin
  if AHandle = nil then
    Exit;
  Handle := AHandle;
  try
    WaitResultFor(
      function: Integer
      begin
        Result := ssh2_sftp_close_handle(Handle);
      end, SFTP_HANDLE_CLOSE_TIMEOUT_MS);
  except
  end;
  AHandle := nil;
end;
function TSFTPWorkerThread.ConnectSession(ANotify: Boolean): Boolean;
var
  RC: Integer;
  AnsiUser, AnsiPwd, AnsiPassphrase: AnsiString;
  PassphrasePtr: PAnsiChar;
begin
  Result := False;
  EnsureSFTPLibLoaded;
  FSocket := TTCPBlockSocket.Create;
  FSocket.ConnectionTimeout := 10000;
  FSocket.SetTimeout(10000);
  FSocket.Connect(FOwner.Host, FOwner.Port);
  if FSocket.LastError <> 0 then
  begin
    FCurrentError := 'TCP connect failed: ' + FSocket.LastErrorDesc;
    if ANotify then
      Synchronize(DoError);
    Exit;
  end;

  FSession := ssh2_session_init_ex(nil, nil, nil, nil);
  if FSession = nil then
  begin
    FCurrentError := 'libssh2_session_init failed';
    if ANotify then
      Synchronize(DoError);
    Exit;
  end;

  RC := ssh2_session_handshake(FSession, FSocket.Socket);
  if RC <> 0 then
  begin
    FCurrentError := 'SSH handshake failed: ' + GetSessionError;
    if ANotify then
      Synchronize(DoError);
    Exit;
  end;

  AnsiUser := AnsiString(FOwner.User);
  AnsiPassphrase := AnsiString(FOwner.Passphrase);
  if AnsiPassphrase = '' then PassphrasePtr := nil
  else PassphrasePtr := PAnsiChar(AnsiPassphrase);

  if Length(FOwner.FKeyData) > 0 then
    RC := ssh2_userauth_publickey_frommemory(FSession,
      PAnsiChar(AnsiUser), Length(AnsiUser),
      PAnsiChar(FOwner.FPubKeyData), Length(FOwner.FPubKeyData),
      PAnsiChar(FOwner.FKeyData), Length(FOwner.FKeyData),
      PassphrasePtr)
  else if FOwner.Password <> '' then
  begin
    AnsiPwd := AnsiString(FOwner.Password);
    RC := ssh2_userauth_password_ex(FSession, PAnsiChar(AnsiUser),
      Length(AnsiUser), PAnsiChar(AnsiPwd), Length(AnsiPwd), nil);
  end
  else
  begin
    FCurrentError := 'No authentication method';
    if ANotify then
      Synchronize(DoError);
    Exit;
  end;

  if RC <> 0 then
  begin
    FCurrentError := 'Authentication failed: ' + GetSessionError;
    if ANotify then
      Synchronize(DoError);
    Exit;
  end;

  ssh2_session_set_blocking(FSession, 0);
  FSFTP := PLIBSSH2_SFTP(WaitPointer(
    function: Pointer
    begin
      Result := ssh2_sftp_init(FSession);
    end));
  if FSFTP = nil then
  begin
    FCurrentError := 'SFTP init failed: ' + GetSessionError;
    if ANotify then
      Synchronize(DoError);
    Exit;
  end;

  Result := True;
  if ANotify then
    Synchronize(DoConnected);
end;

procedure TSFTPWorkerThread.CloseSession;
begin
  if FSFTP <> nil then
  begin
    try ssh2_sftp_shutdown(FSFTP); except end;
    FSFTP := nil;
  end;
  if FSession <> nil then
  begin
    try ssh2_session_disconnect_ex(FSession, LIBSSH2_DISCONNECT_BY_APPLICATION,
      'bye', ''); except end;
    try ssh2_session_free(FSession); except end;
    FSession := nil;
  end;
  FreeAndNil(FSocket);
end;

function TSFTPWorkerThread.ProbeSession: Boolean;
var
  Attrs: TLIBSSH2_SFTP_ATTRIBUTES;
  RC: Integer;
begin
  // A status reply (including permission denied) proves that SFTP is responsive.
  // Only run between commands, never concurrently with another libssh2 call.
  Result := False;
  try
    RC := WaitResultFor(
      function: Integer
      begin
        Result := ssh2_sftp_stat_ex(FSFTP, PAnsiChar(AnsiString('.')), 1,
          LIBSSH2_SFTP_STAT, @Attrs);
      end, SFTP_PROBE_TIMEOUT_MS);
    Result := (RC = 0) or (RC = LIBSSH2_ERROR_SFTP_PROTOCOL);
  except
    on E: Exception do Result := False;
  end;
end;

procedure TSFTPWorkerThread.Execute;
var
  Cmd: TSFTPCommand;
  LastActivity, IdleMs: UInt64;
  Browsing, HasCommand, CanRetry: Boolean;
begin
  try
    if not ConnectSession then Exit;
    Browsing := False;
    LastActivity := TThread.GetTickCount64;
    while not Terminated do
    begin
      HasCommand := PopCommand(Cmd);
      IdleMs := TThread.GetTickCount64 - LastActivity;
      if (FSFTP <> nil) and
         ((HasCommand and (IdleMs >= SFTP_BEFORE_COMMAND_PROBE_MS)) or
          (Browsing and (IdleMs >= SFTP_IDLE_PROBE_MS))) then
      begin
        // Retire a stale transport silently. Reauthenticate only on demand.
        if not ProbeSession then CloseSession;
        LastActivity := TThread.GetTickCount64;
      end;
      if Terminated then Break;
      if not HasCommand then
      begin
        Sleep(25);
        Continue;
      end;

      Browsing := Browsing or (Cmd.Kind = sckListDir);
      CanRetry := (Cmd.Kind = sckListDir) and (FSFTP <> nil);
      repeat
        try
          if (FSFTP = nil) and not ConnectSession(False) then
            raise Exception.Create(FCurrentError);
          if Terminated then Break;
          ProcessCommand(Cmd);
          Break;
        except
          on E: Exception do
          begin
            if Terminated then Break;
            if not CanRetry then
            begin
              if FSFTP = nil then CloseSession;
              FCurrentError := E.Message;
              Synchronize(DoError);
              Break;
            end;
            // Only a read-only listing can safely be replayed once.
            CanRetry := False;
            CloseSession;
          end;
        end;
      until Terminated;
      LastActivity := TThread.GetTickCount64;
    end;
  finally
    CloseSession;
    Synchronize(DoDisconnected);
  end;
end;

procedure TSFTPWorkerThread.ProcessCommand(const ACmd: TSFTPCommand);
begin
  case ACmd.Kind of
    sckListDir: CmdListDir(ACmd.Path1);
    sckDownload: CmdDownload(ACmd.Path1, ACmd.Path2);
    sckUpload: CmdUpload(ACmd.Path1, ACmd.Path2);
    sckDelete: CmdDelete(ACmd.Path1);
    sckRemoveDir: CmdRemoveDir(ACmd.Path1);
    sckMakeDir: CmdMakeDir(ACmd.Path1);
    sckCreateFile: CmdCreateFile(ACmd.Path1);
    sckRename: CmdRename(ACmd.Path1, ACmd.Path2);
    sckDeleteDirRecursive: CmdDeleteDirRecursive(ACmd.Path1);
  end;
end;

procedure TSFTPWorkerThread.CmdListDir(const APath: string);
var
  PathA, NameA: AnsiString;
  Handle: PLIBSSH2_SFTP_HANDLE;
  Buf, LongBuf: TBytes;
  Attrs: TLIBSSH2_SFTP_ATTRIBUTES;
  ReadLen: Integer;
  Entries: TList<TSFTPEntry>;
  Entry: TSFTPEntry;
begin
  PathA := ToUtf8Ansi(APath);
  Handle := PLIBSSH2_SFTP_HANDLE(WaitPointer(
    function: Pointer
    begin
      Result := ssh2_sftp_open_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
        0, 0, LIBSSH2_SFTP_OPENDIR);
    end));
  if Handle = nil then
    raise Exception.Create('Open dir failed: ' + GetSessionError);

  SetLength(Buf, 1024);
  SetLength(LongBuf, 2048);
  Entries := TList<TSFTPEntry>.Create;
  try
    while not Terminated do
    begin
      FillChar(Attrs, SizeOf(Attrs), 0);
      ReadLen := WaitResult(
        function: Integer
        begin
          Result := ssh2_sftp_readdir_ex(Handle, PAnsiChar(@Buf[0]), Length(Buf),
            PAnsiChar(@LongBuf[0]), Length(LongBuf), @Attrs);
        end);
      if ReadLen = 0 then Break;
      if ReadLen < 0 then
      begin
        if (ReadLen = LIBSSH2_ERROR_SFTP_PROTOCOL)
          and Assigned(ssh2_sftp_last_error)
          and (ssh2_sftp_last_error(FSFTP) = LIBSSH2_FX_EOF) then
          Break;
        raise Exception.Create('Read dir failed: ' + GetSFTPError);
      end;
      SetString(NameA, PAnsiChar(@Buf[0]), ReadLen);
      if (NameA = '.') or (NameA = '..') then Continue;
      Entry := Default(TSFTPEntry);
      Entry.Name := TEncoding.UTF8.GetString(Buf, 0, ReadLen);
      Entry.Size := Attrs.filesize;
      Entry.Permissions := Attrs.permissions;
      Entry.IsDir := (Attrs.permissions and S_IFMT) = S_IFDIR;
      if (Attrs.flags and LIBSSH2_SFTP_ATTR_ACMODTIME) <> 0 then
        Entry.Modified := UnixToDateTime(Attrs.mtime, False);
      Entries.Add(Entry);
    end;
    FCurrentPath := APath;
    SetLength(FCurrentEntries, Entries.Count);
    for ReadLen := 0 to Entries.Count - 1 do
      FCurrentEntries[ReadLen] := Entries[ReadLen];
    Synchronize(DoDirListing);
  finally
    Entries.Free;
    CloseHandle(Handle);
  end;
end;

constructor TnbSFTPLocalTarget.Create(const APath: string);
var
  Temp: string;
begin
  inherited Create;
  FPath := ExpandFileName(APath);
  Temp := ExtractFilePath(FPath) + '.nb-' + TGUID.NewGuid.ToString + '.part';
  FStream := TFileStream.Create(Temp, fmCreate, $180);
  FStaging := Temp;
end;

destructor TnbSFTPLocalTarget.Destroy;
begin
  FStream.Free;
  if FStaging <> '' then
    System.SysUtils.DeleteFile(FStaging);
  inherited;
end;

procedure TnbSFTPLocalTarget.Commit;
begin
  FreeAndNil(FStream);
  {$IFDEF MSWINDOWS}
  if FileExists(FPath) then
  begin
    if not Winapi.Windows.ReplaceFile(PChar(FPath), PChar(FStaging), nil, 0, nil, nil) then
      RaiseLastOSError;
  end
  else
  {$ENDIF}
    if not RenameFile(FStaging, FPath) then
      RaiseLastOSError;
  FStaging := '';
end;

procedure TSFTPWorkerThread.CmdDownload(const ARemotePath, ALocalPath: string);
var
  PathA: AnsiString;
  Handle: PLIBSSH2_SFTP_HANDLE;
  Buf: TBytes;
  ReadLen: NativeInt;
  Target: TnbSFTPLocalTarget;
  Attrs: TLIBSSH2_SFTP_ATTRIBUTES;
begin
  PathA := ToUtf8Ansi(ARemotePath);
  FillChar(Attrs, SizeOf(Attrs), 0);
  WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_stat_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
        LIBSSH2_SFTP_STAT, @Attrs);
    end);
  Handle := PLIBSSH2_SFTP_HANDLE(WaitPointer(
    function: Pointer
    begin
      Result := ssh2_sftp_open_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
        LIBSSH2_FXF_READ, 0, LIBSSH2_SFTP_OPENFILE);
    end));
  if Handle = nil then raise Exception.Create('Open remote file failed');

  Target := nil;
  try
    TDirectory.CreateDirectory(TPath.GetDirectoryName(ALocalPath));
    Target := TnbSFTPLocalTarget.Create(ALocalPath);
    SetLength(Buf, 32768);
    FCurrentDone := 0;
    FCurrentTotal := Attrs.filesize;
    repeat
      ReadLen := WaitResult(
        function: Integer
        begin
          Result := ssh2_sftp_read(Handle, PAnsiChar(@Buf[0]), Length(Buf));
        end);
      if ReadLen > 0 then
      begin
        Target.Stream.WriteBuffer(Buf[0], ReadLen);
        Inc(FCurrentDone, ReadLen);
        Synchronize(DoProgress);
      end;
    until (ReadLen <= 0) or Terminated;
    if Terminated then Exit;
    if ReadLen < 0 then raise Exception.Create('Download failed');
    if ((Attrs.flags and LIBSSH2_SFTP_ATTR_SIZE) <> 0) and
       (FCurrentDone <> FCurrentTotal) then
      raise Exception.Create('Download size mismatch');
    Target.Commit;
  finally
    Target.Free;
    CloseHandle(Handle);
  end;
  FCurrentPath := ARemotePath;
  Synchronize(DoTransferDone);
end;

procedure TSFTPWorkerThread.CmdUpload(const ALocalPath, ARemotePath: string);
var
  PathA: AnsiString;
  Handle: PLIBSSH2_SFTP_HANDLE;
  Buf: TBytes;
  ReadLen: Integer;
  WriteLen, Offset: NativeInt;
  Stream: TFileStream;
begin
  Handle := nil;
  Stream := TFileStream.Create(ALocalPath, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Buf, 32768);
    FCurrentDone := 0;
    FCurrentTotal := Stream.Size;
    if Terminated then Exit;
    PathA := ToUtf8Ansi(ARemotePath);
    Handle := PLIBSSH2_SFTP_HANDLE(WaitPointer(
      function: Pointer
      begin
        Result := ssh2_sftp_open_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
          LIBSSH2_FXF_WRITE or LIBSSH2_FXF_CREAT or LIBSSH2_FXF_TRUNC,
          $1A4, LIBSSH2_SFTP_OPENFILE);
      end));
    if Handle = nil then raise Exception.Create('Open remote file failed');
    repeat
      ReadLen := Stream.Read(Buf[0], Length(Buf));
      Offset := 0;
      while (Offset < ReadLen) and not Terminated do
      begin
        WriteLen := WaitResult(
          function: Integer
          begin
            Result := ssh2_sftp_write(Handle, PAnsiChar(@Buf[Offset]),
              ReadLen - Offset);
          end);
        if WriteLen <= 0 then
        begin
          if Terminated then Break;
          raise Exception.Create('Upload failed');
        end;
        Inc(Offset, WriteLen);
        Inc(FCurrentDone, WriteLen);
        Synchronize(DoProgress);
      end;
    until (ReadLen = 0) or Terminated;
    if Terminated then Exit;
    if FCurrentDone <> FCurrentTotal then
      raise Exception.Create('Upload size mismatch');
    // A server can report a delayed write error when closing the handle.
    try
      if WaitResult(
        function: Integer
        begin
          Result := ssh2_sftp_close_handle(Handle);
        end) <> 0 then
        raise Exception.Create('Close uploaded file failed');
    finally
      Handle := nil;
    end;
  finally
    Stream.Free;
    CloseHandle(Handle);
  end;
  if Terminated then Exit;
  FCurrentPath := ARemotePath;
  Synchronize(DoTransferDone);
end;

procedure TSFTPWorkerThread.CmdDelete(const ARemotePath: string);
var
  PathA: AnsiString;
begin
  PathA := ToUtf8Ansi(ARemotePath);
  if WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_unlink_ex(FSFTP, PAnsiChar(PathA), Length(PathA));
    end) <> 0 then
    raise Exception.Create('Delete failed');
  Synchronize(DoOpDone);
end;

procedure TSFTPWorkerThread.CmdRemoveDir(const ARemotePath: string);
var
  PathA: AnsiString;
begin
  PathA := ToUtf8Ansi(ARemotePath);
  if WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_rmdir_ex(FSFTP, PAnsiChar(PathA), Length(PathA));
    end) <> 0 then
    raise Exception.Create('Remove dir failed');
  Synchronize(DoOpDone);
end;

procedure TSFTPWorkerThread.CmdDeleteDirRecursive(const ARemotePath: string);

  procedure DeleteRec(const APath: string);
  var
    PathA, NameA: AnsiString;
    Handle: PLIBSSH2_SFTP_HANDLE;
    Buf, LongBuf: TBytes;
    Attrs: TLIBSSH2_SFTP_ATTRIBUTES;
    ReadLen: Integer;
    EntryPath: string;
  begin
    PathA := ToUtf8Ansi(APath);
    Handle := PLIBSSH2_SFTP_HANDLE(WaitPointer(
      function: Pointer
      begin
        Result := ssh2_sftp_open_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
          0, 0, LIBSSH2_SFTP_OPENDIR);
      end));
    if Handle = nil then
      raise Exception.CreateFmt('DeleteDir: failed to open "%s": %s',
        [APath, GetSFTPError]);
    SetLength(Buf, 1024);
    SetLength(LongBuf, 2048);
    try
      while not Terminated do
      begin
        FillChar(Attrs, SizeOf(Attrs), 0);
        ReadLen := WaitResult(
          function: Integer
          begin
            Result := ssh2_sftp_readdir_ex(Handle,
              PAnsiChar(@Buf[0]), Length(Buf),
              PAnsiChar(@LongBuf[0]), Length(LongBuf), @Attrs);
          end);
        if ReadLen = 0 then Break;
        if ReadLen < 0 then
        begin
          if (ReadLen = LIBSSH2_ERROR_SFTP_PROTOCOL)
            and Assigned(ssh2_sftp_last_error)
            and (ssh2_sftp_last_error(FSFTP) = LIBSSH2_FX_EOF) then
            Break;
          raise Exception.Create('DeleteDir: failed to read directory: ' + GetSFTPError);
        end;
        SetString(NameA, PAnsiChar(@Buf[0]), ReadLen);
        if (NameA = '.') or (NameA = '..') then Continue;
        EntryPath := APath.TrimRight(['/']) + '/' + TEncoding.UTF8.GetString(Buf, 0, ReadLen);
        if (Attrs.permissions and S_IFMT) = S_IFDIR then
          DeleteRec(EntryPath)
        else
        begin
          var FileA := ToUtf8Ansi(EntryPath);
          WaitResult(function: Integer
          begin
            Result := ssh2_sftp_unlink_ex(FSFTP, PAnsiChar(FileA), Length(FileA));
          end);
        end;
      end;
    finally
      CloseHandle(Handle);
    end;
    // удаляем теперь пустую папку
    WaitResult(function: Integer
    begin
      Result := ssh2_sftp_rmdir_ex(FSFTP, PAnsiChar(PathA), Length(PathA));
    end);
  end;

begin
  DeleteRec(ARemotePath);
  Synchronize(DoOpDone);
end;

procedure TSFTPWorkerThread.CmdMakeDir(const ARemotePath: string);
var
  PathA: AnsiString;
begin
  PathA := ToUtf8Ansi(ARemotePath);
  if WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_mkdir_ex(FSFTP, PAnsiChar(PathA), Length(PathA), $1ED);
    end) <> 0 then
    raise Exception.Create('Make dir failed');
  Synchronize(DoOpDone);
end;

procedure TSFTPWorkerThread.CmdCreateFile(const ARemotePath: string);
var
  PathA: AnsiString;
  Handle: PLIBSSH2_SFTP_HANDLE;
begin
  PathA := ToUtf8Ansi(ARemotePath);
  Handle := PLIBSSH2_SFTP_HANDLE(WaitPointer(
    function: Pointer
    begin
      Result := ssh2_sftp_open_ex(FSFTP, PAnsiChar(PathA), Length(PathA),
        LIBSSH2_FXF_WRITE or LIBSSH2_FXF_CREAT or LIBSSH2_FXF_EXCL,
        $1A4, LIBSSH2_SFTP_OPENFILE);
    end));
  if Handle = nil then
    raise Exception.Create('Create remote file failed: ' + GetSFTPError);
  CloseHandle(Handle);
  Synchronize(DoOpDone);
end;

procedure TSFTPWorkerThread.CmdRename(const AOldPath, ANewPath: string);
var
  OldA, NewA: AnsiString;
begin
  OldA := ToUtf8Ansi(AOldPath);
  NewA := ToUtf8Ansi(ANewPath);
  if WaitResult(
    function: Integer
    begin
      Result := ssh2_sftp_rename_ex(FSFTP, PAnsiChar(OldA), Length(OldA),
        PAnsiChar(NewA), Length(NewA), 0);
    end) <> 0 then
    raise Exception.Create('Rename failed');
  Synchronize(DoOpDone);
end;

{ TnbSFTPClient }

constructor TnbSFTPClient.Create(AOwner: TComponent);
begin
  inherited;
  FPort := '22';
end;

destructor TnbSFTPClient.Destroy;
begin
  Disconnect;
  inherited;
end;

procedure TnbSFTPClient.Connect;
begin
  Disconnect;
  FWorker := TSFTPWorkerThread.Create(Self);
  FWorker.Start;
end;

procedure TnbSFTPClient.Disconnect;
begin
  if FWorker <> nil then
  begin
    FWorker.Terminate;
    FWorker.WaitFor;
    FreeAndNil(FWorker);
  end;
end;

procedure TnbSFTPClient.RequestDisconnect;
begin
  if FWorker <> nil then
    FWorker.Terminate;
end;

procedure TnbSFTPClient.SetPrivateKeyFromString(const APrivKeyPEM: AnsiString;
  const APubKey: AnsiString);
begin
  FKeyData := APrivKeyPEM;
  FPubKeyData := APubKey;
end;

procedure TnbSFTPClient.ClearPrivateKeyData;
begin
  FKeyData := '';
  FPubKeyData := '';
end;

procedure TnbSFTPClient.ExportConnectionInfo(out AInfo: TnbSFTPConnectionInfo);
begin
  AInfo.Host := FHost;
  AInfo.Port := FPort;
  AInfo.User := FUser;
  AInfo.Password := FPassword;
  AInfo.Passphrase := FPassphrase;
  AInfo.KeyData := FKeyData;
  AInfo.PubKeyData := FPubKeyData;
end;

procedure TnbSFTPClient.QueueCommand(AKind: TSFTPCommandKind; const APath1,
  APath2: string);
var
  Cmd: TSFTPCommand;
begin
  if FWorker = nil then
  begin
    if Assigned(FOnError) then
      FOnError(Self, 'Not connected');
    Exit;
  end;
  Cmd.Kind := AKind;
  Cmd.Path1 := APath1;
  Cmd.Path2 := APath2;
  FWorker.EnqueueCommand(Cmd);
end;

procedure TnbSFTPClient.ListDir(const APath: string);
begin
  QueueCommand(sckListDir, APath);
end;

procedure TnbSFTPClient.Download(const ARemotePath, ALocalPath: string);
begin
  QueueCommand(sckDownload, ARemotePath, ALocalPath);
end;

procedure TnbSFTPClient.Upload(const ALocalPath, ARemotePath: string);
begin
  QueueCommand(sckUpload, ALocalPath, ARemotePath);
end;

procedure TnbSFTPClient.Delete(const ARemotePath: string);
begin
  QueueCommand(sckDelete, ARemotePath);
end;

procedure TnbSFTPClient.RemoveDir(const ARemotePath: string);
begin
  QueueCommand(sckRemoveDir, ARemotePath);
end;

procedure TnbSFTPClient.DeleteDir(const ARemotePath: string);
begin
  QueueCommand(sckDeleteDirRecursive, ARemotePath);
end;

procedure TnbSFTPClient.MakeDir(const ARemotePath: string);
begin
  QueueCommand(sckMakeDir, ARemotePath);
end;

procedure TnbSFTPClient.CreateFile(const ARemotePath: string);
begin
  QueueCommand(sckCreateFile, ARemotePath);
end;

procedure TnbSFTPClient.Rename(const AOldPath, ANewPath: string);
begin
  QueueCommand(sckRename, AOldPath, ANewPath);
end;

initialization
  GLibLock := TCriticalSection.Create;

finalization
  GLibLock.Free;

end.
