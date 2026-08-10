codeunit 50120 "App B Consumer"
{
    procedure Execute(): Text
    var
        Util: Codeunit "App A Util";
        Cust: Record Customer;
    begin
        if Cust.FindFirst() then
            exit(Util.Shout(Cust.Name));
        exit(Util.Shout('hello'));
    end;
}
