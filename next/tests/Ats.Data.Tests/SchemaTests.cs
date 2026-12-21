using Microsoft.Data.Sqlite;

namespace Ats.Data.Tests;

/// <summary>What the database refuses whatever the program does.</summary>
public class SchemaTests
{
    [Theory]
    [InlineData("INSERT INTO tag(asset_id,device_id,started_at,started_by) VALUES('a1',2,'t','op')")]                  // a tag on two devices
    [InlineData("INSERT INTO tag(asset_id,device_id,started_at,started_by) VALUES('A2',1,'t','op')")]                  // two tags on a device
    [InlineData("INSERT INTO checkout(key,device_id,person_id,kind,one_per_person,started_at,started_by) VALUES('k2',1,2,'assigned',1,'t','op')")]  // a device held twice
    [InlineData("INSERT INTO checkout(key,device_id,person_id,kind,one_per_person,started_at,started_by) VALUES('k2',2,1,'assigned',1,'t','op')")]  // a second device for a student
    [InlineData("UPDATE event SET note = 'x'")]
    [InlineData("DELETE FROM event")]
    [InlineData("INSERT INTO device(serial,type) VALUES('s1','Chromebook')")]                                          // the same serial, other capitals
    [InlineData("UPDATE device SET condition = 'Fine'")]
    public void Refuses(string sql)
    {
        using var tmp = new TempFolder(); using var cn = Filled(tmp);
        Assert.Throws<SqliteException>(() => cn.Run(sql));
    }

    [Theory]
    [InlineData("INSERT INTO checkout(key,device_id,person_id,kind,one_per_person,started_at,started_by) VALUES('k2',2,1,'loan',1,'t','op')")]      // a loaner beside their own
    [InlineData("INSERT INTO checkout(key,device_id,person_id,kind,one_per_person,started_at,started_by) VALUES('k2',2,1,'assigned',0,'t','op')")]  // staff with several
    public void Allows(string sql)
    {
        using var tmp = new TempFolder(); using var cn = Filled(tmp);
        Assert.Equal(1, cn.Run(sql));
    }

    static SqliteConnection Filled(TempFolder tmp)
    {
        var cn = Database.Open(Path.Combine(tmp.Path, "x.db"));
        cn.Run("""
            INSERT INTO device(id,serial,type) VALUES(1,'S1','Chromebook'),(2,'S2','Chromebook');
            INSERT INTO person(id,kind,external_id,name) VALUES(1,'student','900001','A'),(2,'student','900002','B');
            INSERT INTO asset_id(asset_id) VALUES('A1'),('A2');
            INSERT INTO tag(asset_id,device_id,started_at,started_by) VALUES('A1',1,'t','op');
            INSERT INTO checkout(key,device_id,person_id,kind,one_per_person,started_at,started_by) VALUES('k1',1,1,'assigned',1,'t','op');
            INSERT INTO event(id,at,station,operator,action) VALUES('e1','t','x','op','test');
            """);
        return cn;
    }
}
