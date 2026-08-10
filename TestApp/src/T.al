codeunit 50140 "App A Tests"
{
    Subtype = Test;

    [Test]
    procedure ShoutUppercases()
    var
        Util: Codeunit "App A Util";
        Assert: Codeunit "Library Assert";
        Any: Codeunit Any;
        Input: Text;
    begin
        Input := Any.AlphabeticText(10);
        Assert.AreEqual(UpperCase(Input), Util.Shout(Input), 'Shout should uppercase its input');
    end;
}
