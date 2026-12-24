unit SourceFeeder;

interface

type

  TSourceFeeder = class
  private
    FData: AnsiString;
    FPos: Integer;
    FLen: Integer;
    procedure SetText(const Value: string);
    function GetText: string;
  public
    constructor Create;
    destructor Destroy; override;

    function ReadCharFromBuffer(Pos: integer; var r: char): boolean;
    function ReadFromBuffer(Size: Integer; DiscardReadText: Boolean; ReturnAllText: Boolean): String;
    function Done: Boolean;
    function ReadLine: String;
    property Text: string read GetText write SetText;
  end;

implementation

constructor TSourceFeeder.Create;
begin
  inherited;
  FData := '';
  FPos := 0;
  FLen := 0;
end;

destructor TSourceFeeder.Destroy;
begin
  FData := '';
  inherited;
end;

function TSourceFeeder.Done: Boolean;
begin
  Result := FPos >= FLen;
end;

function TSourceFeeder.GetText: string;
begin
  Result := FData;
end;

function TSourceFeeder.ReadCharFromBuffer(Pos: Integer; var r: Char): boolean;
var
  Idx: Integer;
begin
  Idx := FPos + Pos;
  if (Idx > FLen) or (Idx < 1) then begin
    Result := False;
  end else begin
    Result := True;
    r := FData[Idx];
  end;
end;

function TSourceFeeder.ReadFromBuffer(Size: Integer; DiscardReadText: Boolean; ReturnAllText: Boolean): String;
var
  Available: Integer;
begin
  if Size <= 0 then
    Available := 0
  else if FPos + Size > FLen then
    Available := FLen - FPos
  else
    Available := Size;

  if ReturnAllText then begin
    if Available > 0 then
      Result := Copy(FData, FPos + 1, Available)
    else
      Result := '';
    if DiscardReadText then
      Inc(FPos, Available);
  end else begin
    Result := Copy(FData, FPos + Size, 1);
  end;
end;

function TSourceFeeder.ReadLine: String;
var
  StartPos: Integer;
  c, c2: Char;
begin
  StartPos := FPos;
  while FPos < FLen do begin
    c := FData[FPos + 1];
    Inc(FPos);
    if (c = #10) or (c = #13) then begin
      Result := Copy(FData, StartPos + 1, (FPos - 1) - StartPos);
      if FPos < FLen then begin
        c2 := FData[FPos + 1];
        if (c2 = #10) or (c2 = #13) then
          Inc(FPos);
      end;
      Exit;
    end;
  end;
  Result := Copy(FData, StartPos + 1, FPos - StartPos);
end;

procedure TSourceFeeder.SetText(const Value: string);
begin
  FData := Value;
  FLen := Length(FData);
  FPos := 0;
end;

end.
