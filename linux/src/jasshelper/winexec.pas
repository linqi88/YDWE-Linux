unit winexec;
{$mode delphi}
interface
uses Classes, SysUtils, Unix, BaseUnix, Windows;

function StartApp(AppName, ArgStr, workdir: String; Visibility: integer; input, output, error: string): integer;

implementation

function StartApp(AppName, ArgStr, workdir: String; Visibility: integer; input, output, error: string): integer;
var
  Cmd, OldDir, OutDir: string;
  Status: LongInt;
begin
  AppName := FixPath(AppName);
  ArgStr := StringReplace(ArgStr, 'logs\', 'logs/', [rfReplaceAll]);
  Cmd := '"' + AppName + '"';
  if ArgStr <> '' then Cmd := Cmd + ' ' + ArgStr;
  if input <> '' then begin
    input := FixPath(input);
    if not FileExists(input) then begin
      with TFileStream.Create(input, fmCreate) do Free;
    end;
    Cmd := Cmd + ' < "' + input + '"';
  end;
  if output <> '' then begin
    output := FixPath(output);
    OutDir := ExtractFileDir(output);
    if (OutDir <> '') and (not DirectoryExists(OutDir)) then ForceDirectories(OutDir);
    Cmd := Cmd + ' > "' + output + '"';
  end;
  if error <> '' then begin
    error := FixPath(error);
    OutDir := ExtractFileDir(error);
    if (OutDir <> '') and (not DirectoryExists(OutDir)) then ForceDirectories(OutDir);
    Cmd := Cmd + ' 2> "' + error + '"';
  end;

  OldDir := GetCurrentDir;
  try
    if (workdir <> '') and DirectoryExists(FixPath(workdir)) then
      SetCurrentDir(FixPath(workdir));
    Status := fpSystem(Cmd);
    if WIFEXITED(Status) then
      Result := WEXITSTATUS(Status)
    else
      Result := Status;
  finally
    SetCurrentDir(OldDir);
  end;
end;

end.
