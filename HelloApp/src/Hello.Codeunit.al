codeunit 50100 "Bench Hello"
{
    procedure Greet(): Text
    var
        Cust: Record Customer;
        Item: Record Item;
        SalesHeader: Record "Sales Header";
    begin
        if Cust.FindFirst() then
            exit(Cust.Name);
        if Item.FindFirst() then
            exit(Item.Description);
        SalesHeader.SetRange("Document Type", SalesHeader."Document Type"::Order);
        exit('hello');
    end;
}
