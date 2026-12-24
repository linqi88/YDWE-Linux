unit vxFilesys;
{$mode delphi}
interface
uses Windows, SysUtils, Classes;

function GetWindowsDir: TFileName;
function GetTempDir: TFileName;
function TempFile: TFileName;
function GetAppDataDir: TFileName;
function LoadFile(const FileName: TFileName): string;
procedure SaveFile(const FileName: TFileName; const content: string);
function CleanTempFiles : integer;

implementation

var
  used_temp_files: array of string;
  temp_seq: Integer = 0;

function LoadFile(const FileName: TFileName): string;
var
  FN: string;
  FS: TFileStream;
begin
  FN := FixPath(FileName);
  FS := TFileStream.Create(FN, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, FS.Size);
    if FS.Size > 0 then FS.Read(Result[1], FS.Size);
  finally
    FS.Free;
  end;
end;

procedure SaveFile(const FileName: TFileName; const content: string);
var
  FN, Dir: string;
  FS: TFileStream;
begin
  FN := FixPath(FileName);
  Dir := ExtractFileDir(FN);
  if (Dir <> '') and (not DirectoryExists(Dir)) then ForceDirectories(Dir);
  FS := TFileStream.Create(FN, fmCreate);
  try
    if Length(content) > 0 then FS.Write(content[1], Length(content));
  finally
    FS.Free;
  end;
end;

function GetAppDataDir: TFileName;
begin
  Result := GetEnvironmentVariable('HOME');
  if Result = '' then Result := '/tmp';
  Result := IncludeTrailingPathDelimiter(Result) + '.jasshelper';
  ForceDirectories(Result);
end;

function GetWindowsDir: TFileName;
begin
  Result := '/tmp';
end;

function GetTempDir: TFileName;
begin
  Result := GetEnvironmentVariable('TMPDIR');
  if Result = '' then Result := '/tmp';
  Result := IncludeTrailingPathDelimiter(Result) + 'jasshelper_tmp';
  ForceDirectories(Result);
end;

function TempFile: TFileName;
begin
  Inc(temp_seq);
  Result := IncludeTrailingPathDelimiter(GetTempDir) +
    Format('jh_%d_%d.tmp', [GetCurrentProcessId, temp_seq]);
  SaveFile(Result, '');
  SetLength(used_temp_files, Length(used_temp_files) + 1);
  used_temp_files[High(used_temp_files)] := Result;
end;

function CleanTempFiles: integer;
var
  i: Integer;
begin
  for i := Low(used_temp_files) to High(used_temp_files) do
    SysUtils.DeleteFile(used_temp_files[i]);
  Result := Length(used_temp_files);
  SetLength(used_temp_files, 0);
end;

end.
