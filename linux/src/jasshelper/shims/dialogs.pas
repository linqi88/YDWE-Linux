unit Dialogs; {$mode delphi} interface procedure ShowMessage(const Msg: string); implementation procedure ShowMessage(const Msg: string); begin WriteLn(StdErr, Msg); end; end.
