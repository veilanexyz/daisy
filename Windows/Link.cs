using System.IO.Compression;
using System.Buffers.Binary;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;


internal static class Compression
{
    internal const int Limit=8*1024*1024;
    internal static byte[] Pack(byte[] raw){
        if(raw.Length>Limit)throw new IOException();
        using var bufferStream=new MemoryStream();
        var size=new byte[4];
        BinaryPrimitives.WriteInt32BigEndian(size,raw.Length);
        bufferStream.Write(size);
        using(var compressor=new ZLibStream(bufferStream,CompressionLevel.Optimal,true))compressor.Write(raw);
        return bufferStream.ToArray();
    }
    internal static byte[] Unpack(byte[] raw){
        int size=BinaryPrimitives.ReadInt32BigEndian(raw);
        if(size<1||size>Limit)throw new IOException();
        using var reader=new ZLibStream(new MemoryStream(raw,4,raw.Length-4),CompressionMode.Decompress);
        byte[] data=new byte[size];
        reader.ReadExactly(data);
        if(reader.ReadByte()!=-1)throw new IOException();
        return data;
    }
}
internal static class Link
{
    const int Limit=Compression.Limit;
    static bool Local(IPAddress ip)
    {
        if (ip.AddressFamily != AddressFamily.InterNetwork) return false;
        var b=ip.GetAddressBytes();
        return b[0]==10 || b[0]==192 && b[1]==168 || b[0]==172 && b[1]>=16 && b[1]<=31;
    }
    static byte[] Seal(string text,byte[] key,byte[] aad)
    {
        byte[] raw=Compression.Pack(Encoding.UTF8.GetBytes(text));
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
        return new UTF8Encoding(false,true).GetString(Compression.Unpack(raw));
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
        if(size<28||size>Limit+65536)throw new IOException();
        var bytes=new byte[size];
        await stream.ReadExactlyAsync(bytes,cancel);
        return bytes;
    }
    static async Task Exchange(NetworkStream stream,byte[] key,Vault vault,bool host,CancellationTokenSource timeout)
    {
        int sent=0,received=0;
        byte[] token=[];
        byte[] Aad(bool outgoing,int n)=>Encoding.ASCII.GetBytes("daisy2/"+(outgoing?"out/":"in/")+n).Concat(token).ToArray();
        async Task Write(string text){
            timeout.CancelAfter(TimeSpan.FromSeconds(30));
            byte[] frame=Seal(text,key,Aad(host,sent++));
            if(token.Length==0)token=frame[..12];
            await Send(stream,frame,timeout.Token).ConfigureAwait(false);
        }
        async Task<string> Next(){
            timeout.CancelAfter(TimeSpan.FromSeconds(30));
            byte[] frame=await Read(stream,timeout.Token).ConfigureAwait(false);
            string text=Open(frame,key,Aad(!host,received++));
            if(token.Length==0)token=frame[..12];
            return text;
        }
        if(!host)await Write(vault.Device);
        string[] fields=(await Next()).Split(':');
        string peer=fields[0];
        if(fields.Length!=(host?1:2)||Vault.Id(peer)!=peer||peer==vault.Device)throw new IOException();
        await Write((host?vault.Device+":":"")+vault.Cursor(peer));
        long after=long.Parse(host?await Next():fields[1]);
        if(after<0)throw new IOException();
        async Task Push(){
            while(true){
                var (seq,text)=vault.Page(after,peer);
                await Write(text);
                if(text=="end")return;
                after=seq;
            }
        }
        async Task Pull(){
            while(true){
                string text=await Next();
                timeout.Token.ThrowIfCancellationRequested();
                if(text=="end")return;
                vault.Apply(text,peer);
            }
        }
        if(host){
            await Pull();
            await Push();
            if(await Next()!="ok")throw new IOException();
        }else{
            await Push();
            await Pull();
            await Write("ok");
        }
    }
    internal static async Task Host(Vault local,Action<string> announce,CancellationToken cancel,IPAddress? testIp=null)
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
        await Exchange(peer.GetStream(),key,local,true,timeout);
    }
    internal static async Task Join(Vault local,string code,CancellationToken cancel,bool test=false)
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
        await Exchange(peer.GetStream(),key,local,false,timeout);
    }
}
