using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Encodings.Web;

// SQLite is shipped with Windows 10+. SQL text is constant, all values are bound.
internal sealed class Database : IDisposable
{
#if INTEROP
    const string Library="libsqlite3.dylib";
#else
    const string Library="winsqlite3.dll";
#endif
    [DllImport(Library)] static extern int sqlite3_open_v2([MarshalAs(UnmanagedType.LPUTF8Str)]string path,out nint db,int flags,nint vfs);
    [DllImport(Library)] static extern int sqlite3_close(nint db);
    [DllImport(Library)] static extern int sqlite3_prepare_v2(nint db,[MarshalAs(UnmanagedType.LPUTF8Str)]string sql,int size,out nint stmt,nint tail);
    [DllImport(Library)] static extern int sqlite3_bind_text(nint stmt,int i,[MarshalAs(UnmanagedType.LPUTF8Str)]string text,int size,nint copy);
    [DllImport(Library)] static extern int sqlite3_step(nint stmt);
    [DllImport(Library)] static extern int sqlite3_column_count(nint stmt);
    [DllImport(Library)] static extern nint sqlite3_column_text(nint stmt,int i);
    [DllImport(Library)] static extern int sqlite3_finalize(nint stmt);
    nint db;
    public Database(string path){
        if(sqlite3_open_v2(path,out db,6,0)!=0){Dispose();throw new IOException();}
    }
    public void Dispose(){if(db!=0){sqlite3_close(db);db=0;}}
    public IEnumerable<string[]> Rows(string sql,params string[] args){
        if(db==0||sqlite3_prepare_v2(db,sql,-1,out var stmt,0)!=0)throw new IOException();
        try {
            for(int i=0;i<args.Length;i++)
                if(sqlite3_bind_text(stmt,i+1,args[i],-1,-1)!=0)throw new IOException();
            while(true){
                int rc=sqlite3_step(stmt);
                if(rc==101)yield break;
                if(rc!=100)throw new IOException();
                var row=new string[sqlite3_column_count(stmt)];
                for(int i=0;i<row.Length;i++)row[i]=Marshal.PtrToStringUTF8(sqlite3_column_text(stmt,i))??"";
                yield return row;
            }
        }finally{sqlite3_finalize(stmt);}
    }
    public string? Run(string sql,params string[] args)=>Rows(sql,args).FirstOrDefault()?[0];
    public void Transaction(Action work){
        Run("BEGIN IMMEDIATE");
        try{work();Run("COMMIT");}catch{Run("ROLLBACK");throw;}
    }
}

internal sealed class Vault : IDisposable
{
    readonly Database db;
    readonly object gate=new();
    readonly Dictionary<string,int> kinds=new();
    readonly byte[] key;
    public string Device {get;}
    static readonly JsonSerializerOptions Compact=new(){Encoder=JavaScriptEncoder.UnsafeRelaxedJsonEscaping};
    public static string Id(string s)=>Guid.ParseExact(s,"D").ToString("D").ToUpperInvariant();
    string? Meta(string k)=>db.Run("SELECT v FROM meta WHERE k=?",k);
    void Set(string k,string v)=>db.Run("INSERT OR REPLACE INTO meta VALUES(?,?)",k,v);
    string Tag(string kind)=>Convert.ToBase64String(HMACSHA256.HashData(key,Encoding.UTF8.GetBytes(kind)));
    string Seal(string id,string text){
        byte[] raw=Encoding.UTF8.GetBytes(text);
        if(raw.Length>=1024&&raw.Length<=Compression.Limit){
            byte[] packed=Compression.Pack(raw);
            if(packed.Length+1<raw.Length)raw=[1,..packed];
        }
        var b=new byte[raw.Length+28];
        RandomNumberGenerator.Fill(b.AsSpan(0,12));
        using var aes=new AesGcm(key,16);
        aes.Encrypt(b.AsSpan(0,12),raw,b.AsSpan(28),b.AsSpan(12,16),Encoding.UTF8.GetBytes(id));
        return Convert.ToBase64String(b);
    }
    string Open(string id,string body){
        byte[] b=Convert.FromBase64String(body),raw=new byte[b.Length-28];
        using var aes=new AesGcm(key,16);
        aes.Decrypt(b.AsSpan(0,12),b.AsSpan(28),b.AsSpan(12,16),raw,Encoding.UTF8.GetBytes(id));
        return Encoding.UTF8.GetString(raw[0]==1?Compression.Unpack(raw[1..]):raw);
    }
    public Vault(string path
#if INTEROP
        ,byte[] testKey
#endif
    ){
        db=new Database(path);
        try{
            db.Run("PRAGMA secure_delete=ON");
            db.Run("CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY,v TEXT NOT NULL)");
            db.Run("CREATE TABLE IF NOT EXISTS items(seq INTEGER PRIMARY KEY AUTOINCREMENT,id TEXT UNIQUE NOT NULL,stamp INTEGER NOT NULL,tag TEXT NOT NULL,done INTEGER NOT NULL,origin TEXT NOT NULL,body TEXT NOT NULL)");
            db.Run("CREATE INDEX IF NOT EXISTS by_practice ON items(tag,stamp DESC,id)");
            db.Run("CREATE INDEX IF NOT EXISTS drafts ON items(tag,done,stamp DESC)");
            string? existing=Meta("device");
            Device=existing??Guid.NewGuid().ToString().ToUpperInvariant();
#if INTEROP
            key=testKey.ToArray();
#else
            key=existing==null?RandomNumberGenerator.GetBytes(32):
                ProtectedData.Unprotect(Convert.FromBase64String(Meta("wrapped")!),null,DataProtectionScope.CurrentUser);
#endif
            if(existing==null){
                db.Transaction(()=>{
                    if(Meta("device")!=null||db.Run("SELECT 1 FROM items LIMIT 1")!=null)throw new IOException();
#if !INTEROP
                    Set("wrapped",Convert.ToBase64String(ProtectedData.Protect(key,null,DataProtectionScope.CurrentUser)));
                    if(!ProtectedData.Unprotect(Convert.FromBase64String(Meta("wrapped")!),null,DataProtectionScope.CurrentUser).SequenceEqual(key))
                        throw new IOException();
#endif
                    Set("device",Device);
                    Set("check",Seal("device",Device));
                });
            }else if(Open("device",Meta("check")!)!=Device)throw new IOException();
        }catch{Dispose();throw;}
    }
    public void Dispose(){lock(gate){db.Dispose();if(key!=null)CryptographicOperations.ZeroMemory(key);}}
    static string Prop(JsonElement e,string k)=>e.GetProperty(k).GetString()??throw new IOException();
    static long Stamp(JsonElement e){
        double seconds=e.GetProperty("updated").GetDouble();
        if(!(Math.Abs(seconds)<1e11))throw new IOException();
        return checked((long)Math.Round(seconds*1000,MidpointRounding.AwayFromZero));
    }
    static string Revision(JsonElement e)=>e.TryGetProperty("revision",out var r)?Id(r.GetString()!):"";
    bool Deleted(string id)=>db.Run("SELECT done FROM items WHERE id=?",id)=="2";
    void Erase(string id,string origin){
        if(!Deleted(id))db.Run("INSERT OR REPLACE INTO items(id,stamp,tag,done,origin,body) VALUES(?,0,'',2,?,'')",id,origin);
    }
    void Put(JsonElement e,string origin,bool edit=false){
        string id=Id(Prop(e,"id")),kind=Prop(e,"kind"),revision=Revision(e);
        int index=e.GetProperty("index").GetInt32();
        long stamp=Stamp(e);
        bool finished=e.GetProperty("finished").GetBoolean();
        if(index<0||index>=kinds[kind]||e.GetProperty("answers").EnumerateObject().Any(x=>x.Value.ValueKind!=JsonValueKind.String))
            throw new IOException();
        if(Deleted(id)){if(edit)throw new IOException();return;}
        string? body=db.Run("SELECT body FROM items WHERE id=?",id);
        if(body!=null){
            var old=JsonSerializer.Deserialize<JsonElement>(Open(id,body));
            if(stamp<Stamp(old)||stamp==Stamp(old)&&string.CompareOrdinal(revision,Revision(old))<=0){
                if(edit)throw new IOException();
                return;
            }
        }
        string text=JsonSerializer.Serialize(e,Compact);
        string encrypted=Seal(id,text);
        db.Run("INSERT OR REPLACE INTO items(id,stamp,tag,done,origin,body) VALUES(?,?,?,?,?,?)",
            id,stamp.ToString(),Tag(kind),finished?"1":"0",origin,encrypted);
        if(!edit&&origin==""&&Open(id,db.Run("SELECT body FROM items WHERE id=?",id)!)!=text)throw new IOException();
    }
    JsonElement Decode(string[] row)=>JsonSerializer.Deserialize<JsonElement>(Open(row[0],row[1]));
    public object Request(JsonElement msg){
        lock(gate){
            string op=Prop(msg,"op");
            if(op=="init"){
                kinds.Clear();
                foreach(var k in msg.GetProperty("kinds").EnumerateObject())kinds.Add(k.Name,k.Value.GetInt32());
                if(msg.TryGetProperty("legacy",out var old))db.Transaction(()=>{
                    if(old.GetProperty("version").GetInt32()!=1)throw new IOException();
                    foreach(var e in old.GetProperty("entries").EnumerateArray())Put(e,"");
                    foreach(var id in old.GetProperty("deleted").EnumerateArray())Erase(Id(id.GetString()!),"");
                });
                return true;
            }
            if(kinds.Count==0)throw new IOException();
            switch(op){
                case "summary":
                    return kinds.Keys.ToDictionary(k=>k,k=>{
                        string tag=Tag(k);
                        var stats=db.Rows("SELECT COUNT(*),COALESCE(MAX(stamp),0) FROM items WHERE tag=?",tag).Single();
                        var draft=db.Rows("SELECT id,body FROM items WHERE tag=? AND done=0 ORDER BY stamp DESC,id LIMIT 1",tag).FirstOrDefault();
                        return new {count=int.Parse(stats[0]),latest=long.Parse(stats[1]),draft=draft==null?(JsonElement?)null:Decode(draft)};
                    });
                case "page":
                    return db.Rows("SELECT id,body FROM items WHERE tag=? ORDER BY stamp DESC,id LIMIT 25 OFFSET ?",
                        Tag(Prop(msg,"kind")),msg.GetProperty("offset").GetInt32().ToString()).Select(Decode).ToArray();
                case "put":db.Transaction(()=>Put(msg.GetProperty("entry"),"",true));return true;
                case "delete":db.Transaction(()=>Erase(Id(Prop(msg,"id")),""));return true;
                default:throw new IOException();
            }
        }
    }
    public long Cursor(string peer){lock(gate)return long.Parse(Meta("peer:"+peer)??"0");}
    public (long seq,string text) Page(long after,string peer){
        lock(gate){
            var lines=new StringBuilder();
            int size=0;
            foreach(var r in db.Rows("SELECT id,body,seq,done FROM items WHERE seq>? AND origin<>? ORDER BY seq LIMIT 64",after.ToString(),peer)){
                string line=r[3]=="2"?"-"+r[0]:Open(r[0],r[1]);
                size+=Encoding.UTF8.GetByteCount(line)+1;
                if(lines.Length>0&&size>262144)break;
                after=long.Parse(r[2]);
                lines.Append('\n').Append(line);
            }
            return (after,lines.Length==0?"end":after.ToString()+lines);
        }
    }
    public void Apply(string text,string peer){
        var lines=text.Split('\n',66);
        long seq=long.Parse(lines[0]);
        if(lines.Length<2||lines.Length>65)throw new IOException();
        lock(gate)db.Transaction(()=>{
            if(seq<=Cursor(peer))throw new IOException();
            foreach(string line in lines.Skip(1)){
                if(line.StartsWith('-'))Erase(Id(line[1..]),peer);
                else Put(JsonSerializer.Deserialize<JsonElement>(line),peer);
            }
            Set("peer:"+peer,seq.ToString());
        });
    }
}
