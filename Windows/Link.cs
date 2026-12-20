using System.Buffers.Binary;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

internal static class Link
{
    const int Limit = 8*1024*1024;
    static readonly byte[] Incoming = "daisy1/in"u8.ToArray();
    static byte[] Outgoing(byte[] request) => "daisy1/out"u8.ToArray().Concat(request.Take(12)).ToArray();
    static bool Local(IPAddress ip)
    {
        if (ip.AddressFamily != AddressFamily.InterNetwork) return false;
        var b=ip.GetAddressBytes();
        return b[0]==10 || b[0]==192 && b[1]==168 || b[0]==172 && b[1]>=16 && b[1]<=31;
    }
    static byte[] Seal(string text,byte[] key,byte[] aad)
    {
        byte[] raw=Encoding.UTF8.GetBytes(text);
        if(raw.Length+28>Limit)throw new IOException();
        byte[] buffer=new byte[raw.Length+28];
        RandomNumberGenerator.Fill(buffer.AsSpan(0,12));
        using var aes=new AesGcm(key,16);
        aes.Encrypt(buffer.AsSpan(0,12),raw,buffer.AsSpan(12,raw.Length),buffer.AsSpan(12+raw.Length,16),aad);
        return buffer;
    }
    static string Open(byte[] buffer,byte[] key,byte[] aad)
    {
        byte[] raw=new byte[buffer.Length-28];
        using var aes=new AesGcm(key,16);
        aes.Decrypt(buffer.AsSpan(0,12),buffer.AsSpan(12,raw.Length),buffer.AsSpan(12+raw.Length,16),raw,aad);
        string text=Encoding.UTF8.GetString(raw);
        using var doc=JsonDocument.Parse(text);
        if(doc.RootElement.GetProperty("version").GetInt32()!=1)throw new IOException();
        return text;
    }
    static async Task Send(NetworkStream stream,byte[] bytes,CancellationToken cancel)
    {
        var prefix=new byte[4];
        BinaryPrimitives.WriteInt32BigEndian(prefix,bytes.Length);
        await stream.WriteAsync(prefix,cancel);
        await stream.WriteAsync(bytes,cancel);
    }
    static async Task<byte[]> Read(NetworkStream stream,CancellationToken cancel)
    {
        var prefix=new byte[4];
        await stream.ReadExactlyAsync(prefix,cancel);
        int size=BinaryPrimitives.ReadInt32BigEndian(prefix);
        if(size<28||size>Limit)throw new IOException();
        var bytes=new byte[size];
        await stream.ReadExactlyAsync(bytes,cancel);
        return bytes;
    }
    internal static async Task<string> Host(string local,Action<string> announce,CancellationToken cancel,IPAddress? testIp=null)
    {
        var ip=testIp??NetworkInterface.GetAllNetworkInterfaces()
            .Where(n=>n.OperationalStatus==OperationalStatus.Up)
            .OrderByDescending(n=>n.NetworkInterfaceType==NetworkInterfaceType.Wireless80211)
            .SelectMany(n=>n.GetIPProperties().UnicastAddresses).Select(a=>a.Address).First(Local);
        byte[] key=RandomNumberGenerator.GetBytes(16);
        using var listener=new TcpListener(ip,0);
        listener.Start(1);
        string code=Convert.ToBase64String(key).TrimEnd('=').Replace('+','-').Replace('/','_');
        announce($"{listener.LocalEndpoint}/{code}");
        using var timeout=CancellationTokenSource.CreateLinkedTokenSource(cancel);
        timeout.CancelAfter(TimeSpan.FromMinutes(3));
        using var peer=await listener.AcceptTcpClientAsync(timeout.Token);
        listener.Stop();
        timeout.CancelAfter(TimeSpan.FromSeconds(30));
        var stream=peer.GetStream();
        var request=await Read(stream,timeout.Token);
        var other=Open(request,key,Incoming);
        await Send(stream,Seal(local,key,Outgoing(request)),timeout.Token);
        return other;
    }
    internal static async Task<string> Join(string local,string code,CancellationToken cancel,bool test=false)
    {
        string[] fields=code.Split(':','/');
        if(fields.Length!=3||fields[2].Length!=22)throw new IOException();
        var ip=IPAddress.Parse(fields[0]);
        if(ip.ToString()!=fields[0]||!(Local(ip)||test&&ip.Equals(IPAddress.Loopback)))throw new IOException();
        int port=ushort.Parse(fields[1]);
        if(port<1024)throw new IOException();
        byte[] key=Convert.FromBase64String(fields[2].Replace('-','+').Replace('_','/')+"==");
        using var timeout=CancellationTokenSource.CreateLinkedTokenSource(cancel);
        timeout.CancelAfter(TimeSpan.FromSeconds(30));
        using var peer=new TcpClient();
        await peer.ConnectAsync(ip,port,timeout.Token);
        var stream=peer.GetStream();
        var request=Seal(local,key,Incoming);
        await Send(stream,request,timeout.Token);
        return Open(await Read(stream,timeout.Token),key,Outgoing(request));
    }
}
