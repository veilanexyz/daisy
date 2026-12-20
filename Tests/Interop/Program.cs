using System.Net;
using System.Text.Json;
using System.Security.Cryptography;
var key=RandomNumberGenerator.GetBytes(32);
var directory=Directory.CreateTempSubdirectory();
try{
    var path=Path.Combine(directory.FullName,"journal.sqlite3");
    var init=JsonSerializer.Deserialize<JsonElement>("""{"op":"init","kinds":{"diary":10},"legacy":{"version":1,"entries":[],"deleted":["16C34DA6-F0EC-449C-86CF-18B670F816EF"]}}""");
    using(var vault=new Vault(path,key)){
        vault.Request(init);
        using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        await Link.Host(vault,Console.WriteLine,stop.Token,IPAddress.Loopback);
    }
    using var reopened=new Vault(path,key);
    reopened.Request(init);
    var result=(JsonElement[])reopened.Request(JsonSerializer.Deserialize<JsonElement>("""{"op":"page","kind":"diary","offset":0}"""));
    if(result.Single().GetProperty("answers").GetProperty("event").GetString()!="Апрель")throw new Exception();
    var summary=JsonSerializer.SerializeToElement(reopened.Request(JsonSerializer.Deserialize<JsonElement>("""{"op":"summary"}""")));
    if(summary.GetProperty("diary").GetProperty("count").GetInt32()!=1)throw new Exception();
    try{using var wrong=new Vault(path,RandomNumberGenerator.GetBytes(32));throw new Exception();}
    catch(CryptographicException){}
    Console.Error.WriteLine("OK · C# host received an encrypted entry, reopened DB and rejected wrong key");
}finally{directory.Delete(true);}
