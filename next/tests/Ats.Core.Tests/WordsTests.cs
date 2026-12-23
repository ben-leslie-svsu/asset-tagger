namespace Ats.Core.Tests;

public sealed class WordsTests
{
    [Fact]
    public void An_email_is_a_person_and_keeps_its_sn_start()
    {
        Assert.Equal("sn.jones@example.org", Words.CleanSerial("sn.jones@example.org", Settings.Usual), ignoreCase: true);
        Assert.Equal("sn-lee@example.org", Words.CleanSerial("sn-lee@example.org", Settings.Usual), ignoreCase: true);
        Assert.Equal("5CD0000091", Words.CleanSerial("SN: 5CD0000091", Settings.Usual), ignoreCase: true);   // a serial still loses it
    }
}
