unit storm;
{$mode delphi}
interface
uses Windows, Classes, SysUtils;

const
  MOAU_OPEN_EXISTING = 0;
  MOAU_MAINTAIN_LISTFILE = 1;
  MAFA_REPLACE_EXISTING = $80000000;
  MAFA_COMPRESS = $00000200;
  MAFA_COMPRESS_DEFLATE = $02;
  Z_BEST_COMPRESSION = 9;

function MpqOpenArchiveForUpdate(lpFileName: PChar; dwFlags: DWORD; dwMaximumFilesInArchive: DWORD): THandle;
function MPQFileExists(hMPQ: THandle; lpFileName: PChar): Boolean;
function MPQExtractFileTo(hMPQ: THandle; lpToExtract: PChar; lpExtracted: PChar): Boolean;
function MpqDeleteFile(hMPQ: THandle; lpFileName: PChar): Boolean;
function MpqAddFileToArchiveEx(hMPQ: THandle; lpSourceFileName: PChar; lpDestFileName: PChar; dwFlags, dwCompressionType, dwCompressLevel: DWORD): Boolean;
function MpqCompactArchive(hMPQ: THandle): Boolean;
function MpqCloseUpdatedArchive(hMPQ: THandle; dwUnknown2: DWORD): Boolean;

implementation

const
  LIBSTORM = 'libstorm.so.9';
  MPQ_FILE_COMPRESS = $00000200;
  MPQ_FILE_REPLACEEXISTING = $80000000;
  MPQ_COMPRESSION_ZLIB = $02;
  SFILE_OPEN_FROM_MPQ = 0;

function SFileOpenArchive(szMpqName: PChar; dwPriority: DWORD; dwFlags: DWORD; out phMpq: THandle): ByteBool; cdecl; external LIBSTORM;
function SFileCloseArchive(hMpq: THandle): ByteBool; cdecl; external LIBSTORM;
function SFileHasFile(hMpq: THandle; szFileName: PChar): ByteBool; cdecl; external LIBSTORM;
function SFileExtractFile(hMpq: THandle; szToExtract: PChar; szExtracted: PChar; dwSearchScope: DWORD): ByteBool; cdecl; external LIBSTORM;
function SFileRemoveFile(hMpq: THandle; szFileName: PChar; dwSearchScope: DWORD): ByteBool; cdecl; external LIBSTORM;
function SFileAddFileEx(hMpq: THandle; szFileName: PChar; szArchivedName: PChar; dwFlags: DWORD; dwCompression: DWORD; dwCompressionNext: DWORD): ByteBool; cdecl; external LIBSTORM;
function SFileCompactArchive(hMpq: THandle; szListFile: PChar; bReserved: ByteBool): ByteBool; cdecl; external LIBSTORM;

function MpqOpenArchiveForUpdate(lpFileName: PChar; dwFlags: DWORD; dwMaximumFilesInArchive: DWORD): THandle;
var
  H: THandle;
  FN: string;
begin
  H := 0;
  FN := FixPath(string(lpFileName));
  if not SFileOpenArchive(PChar(FN), 0, 0, H) then
    raise Exception.Create('SFileOpenArchive failed: ' + FN);
  Result := H;
end;

function MPQFileExists(hMPQ: THandle; lpFileName: PChar): Boolean;
begin
  Result := SFileHasFile(hMPQ, lpFileName);
end;

function MPQExtractFileTo(hMPQ: THandle; lpToExtract: PChar; lpExtracted: PChar): Boolean;
var
  Dst, Dir: string;
begin
  Dst := FixPath(string(lpExtracted));
  Dir := ExtractFileDir(Dst);
  if (Dir <> '') and (not DirectoryExists(Dir)) then ForceDirectories(Dir);
  Result := SFileExtractFile(hMPQ, lpToExtract, PChar(Dst), SFILE_OPEN_FROM_MPQ);
end;

function MpqDeleteFile(hMPQ: THandle; lpFileName: PChar): Boolean;
begin
  Result := SFileRemoveFile(hMPQ, lpFileName, SFILE_OPEN_FROM_MPQ);
end;

function MpqAddFileToArchiveEx(hMPQ: THandle; lpSourceFileName: PChar; lpDestFileName: PChar; dwFlags, dwCompressionType, dwCompressLevel: DWORD): Boolean;
var
  Src: string;
begin
  Src := FixPath(string(lpSourceFileName));
  Result := SFileAddFileEx(hMPQ, PChar(Src), lpDestFileName,
    MPQ_FILE_COMPRESS or MPQ_FILE_REPLACEEXISTING, MPQ_COMPRESSION_ZLIB, MPQ_COMPRESSION_ZLIB);
end;

function MpqCompactArchive(hMPQ: THandle): Boolean;
begin
  Result := SFileCompactArchive(hMPQ, nil, False);
end;

function MpqCloseUpdatedArchive(hMPQ: THandle; dwUnknown2: DWORD): Boolean;
begin
  Result := SFileCloseArchive(hMPQ);
end;

end.
