unit Windows;
{$mode delphi}
interface
uses SysUtils, Classes, BaseUnix;

const
  MAX_PATH = 4096;
  SW_HIDE = 0;
  SW_SHOWNORMAL = 1;
  MB_OK = 0;
  MB_ICONSTOP = 16;
  RT_RCDATA = PChar(10);
  ERROR_FILE_EXISTS = 80;

type
  DWORD = Cardinal;
  LCID = Cardinal;
  HWND = PtrUInt;
  HINST = PtrUInt;
  HRSRC = PtrUInt;
  HGLOBAL = PtrUInt;
  BOOL = LongBool;

function FixPath(const S: string): string;
function GetTickCount: DWORD;
function FindResource(hModule: HINST; lpName, lpType: PChar): HRSRC;
function LoadResource(hModule: HINST; hResInfo: HRSRC): HGLOBAL;
function LockResource(hResData: HGLOBAL): Pointer;
function SizeofResource(hModule: HINST; hResInfo: HRSRC): DWORD;
function MessageBox(hWnd: HWND; lpText, lpCaption: PChar; uType: Cardinal): Integer;
function CopyFile(lpExistingFileName, lpNewFileName: PChar; bFailIfExists: BOOL): BOOL;
function DeleteFile(lpFileName: PChar): BOOL;
function CreateDirectory(lpPathName: PChar; lpSecurityAttributes: Pointer): BOOL;
function GetCurrentProcessId: DWORD;

implementation

function FixPath(const S: string): string;
begin
  Result := StringReplace(S, '\', '/', [rfReplaceAll]);
end;

function GetTickCount: DWORD;
begin
  Result := DWORD(SysUtils.GetTickCount64 and $FFFFFFFF);
end;

function FindResource(hModule: HINST; lpName, lpType: PChar): HRSRC;
begin
  Result := 0;
end;

function LoadResource(hModule: HINST; hResInfo: HRSRC): HGLOBAL;
begin
  Result := 0;
end;

function LockResource(hResData: HGLOBAL): Pointer;
begin
  Result := nil;
end;

function SizeofResource(hModule: HINST; hResInfo: HRSRC): DWORD;
begin
  Result := 0;
end;

function MessageBox(hWnd: HWND; lpText, lpCaption: PChar; uType: Cardinal): Integer;
begin
  WriteLn(StdErr, '[', lpCaption, '] ', lpText);
  Result := 1;
end;

function CopyFile(lpExistingFileName, lpNewFileName: PChar; bFailIfExists: BOOL): BOOL;
var
  Src, Dst, Dir: string;
  FSIn, FSOut: TFileStream;
begin
  Result := False;
  Src := FixPath(string(lpExistingFileName));
  Dst := FixPath(string(lpNewFileName));
  if bFailIfExists and FileExists(Dst) then Exit;
  Dir := ExtractFileDir(Dst);
  if (Dir <> '') and (not DirectoryExists(Dir)) then ForceDirectories(Dir);
  try
    FSIn := TFileStream.Create(Src, fmOpenRead or fmShareDenyNone);
    try
      FSOut := TFileStream.Create(Dst, fmCreate);
      try
        FSOut.CopyFrom(FSIn, 0);
        Result := True;
      finally
        FSOut.Free;
      end;
    finally
      FSIn.Free;
    end;
  except
    Result := False;
  end;
end;

function DeleteFile(lpFileName: PChar): BOOL;
begin
  Result := SysUtils.DeleteFile(FixPath(string(lpFileName)));
end;

function CreateDirectory(lpPathName: PChar; lpSecurityAttributes: Pointer): BOOL;
begin
  Result := ForceDirectories(FixPath(string(lpPathName)));
end;

function GetCurrentProcessId: DWORD;
begin
  Result := DWORD(fpGetPid);
end;

end.
