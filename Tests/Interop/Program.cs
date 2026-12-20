using System.Net;
using System.Text.Json;
var sample="""{"version":1,"entries":[],"deleted":["16C34DA6-F0EC-449C-86CF-18B670F816EF"]}""";
using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(15));
var result=await Link.Host(sample,Console.WriteLine,stop.Token,IPAddress.Loopback);
using var doc=JsonDocument.Parse(result);
if(doc.RootElement.GetProperty("entries")[0].GetProperty("answers").GetProperty("event").GetString()!="Апрель") throw new Exception();
Console.Error.WriteLine("OK · Windows host received a test diary");
