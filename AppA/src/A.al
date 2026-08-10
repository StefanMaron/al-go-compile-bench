codeunit 50100 "App A Util"
{
    procedure Shout(Input: Text): Text
    begin
        exit(UpperCase(Input));
    end;
}
