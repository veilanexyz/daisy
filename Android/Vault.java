package org.daisyjournal.daisy;

import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.io.*;
import java.security.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import org.json.*;
import static java.nio.charset.StandardCharsets.UTF_8;

final class Vault implements Link.Store, AutoCloseable {
    private static final String ALIAS="daisy.journal.v2";
    private final SQLiteDatabase db;
    private final SecretKey key;
    private final String device;
    private JSONObject kinds;

    private String scalar(String sql,String... args){
        try(Cursor c=db.rawQuery(sql,args)){return c.moveToFirst()?c.getString(0):null;}
    }
    private String meta(String k){return scalar("SELECT v FROM meta WHERE k=?",k);}
    private void set(String k,String v){db.execSQL("INSERT OR REPLACE INTO meta VALUES(?,?)",new Object[]{k,v});}
    private interface Work {void run() throws Exception;}
    private void transaction(Work work) throws Exception {
        db.beginTransaction();
        try{work.run();db.setTransactionSuccessful();}finally{db.endTransaction();}
    }

    private static byte[] seal(SecretKey secret,String id,byte[] raw) throws Exception {
        Cipher aes=Cipher.getInstance("AES/GCM/NoPadding");
        aes.init(Cipher.ENCRYPT_MODE,secret);
        aes.updateAAD(id.getBytes(UTF_8));
        if(aes.getIV().length!=12)throw new IOException();
        ByteArrayOutputStream data=new ByteArrayOutputStream();
        data.write(aes.getIV());
        data.write(aes.doFinal(raw));
        return data.toByteArray();
    }
    private static byte[] open(SecretKey secret,String id,byte[] data) throws Exception {
        Cipher aes=Cipher.getInstance("AES/GCM/NoPadding");
        aes.init(Cipher.DECRYPT_MODE,secret,new GCMParameterSpec(128,data,0,12));
        aes.updateAAD(id.getBytes(UTF_8));
        return aes.doFinal(data,12,data.length-12);
    }
    private String tag(String kind) throws Exception {
        Mac mac=Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(key.getEncoded(),"HmacSHA256"));
        return Base64.getEncoder().encodeToString(mac.doFinal(kind.getBytes(UTF_8)));
    }
    Vault(Context context) throws Exception {
        db=context.openOrCreateDatabase("journal.sqlite3",Context.MODE_PRIVATE,null);
        try{
            scalar("PRAGMA secure_delete=ON");
            db.execSQL("CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY,v TEXT NOT NULL)");
            db.execSQL("CREATE TABLE IF NOT EXISTS items(seq INTEGER PRIMARY KEY AUTOINCREMENT,id TEXT UNIQUE NOT NULL,stamp INTEGER NOT NULL,tag TEXT NOT NULL,done INTEGER NOT NULL,origin TEXT NOT NULL,body BLOB NOT NULL)");
            db.execSQL("CREATE INDEX IF NOT EXISTS by_practice ON items(tag,stamp DESC,id)");
            db.execSQL("CREATE INDEX IF NOT EXISTS drafts ON items(tag,done,stamp DESC)");
            KeyStore keys=KeyStore.getInstance("AndroidKeyStore");
            keys.load(null);
            String existing=meta("device");
            if(existing==null){
                device=UUID.randomUUID().toString().toUpperCase(Locale.ROOT);
                byte[] raw=new byte[32];
                new SecureRandom().nextBytes(raw);
                key=new SecretKeySpec(raw,"AES");
                transaction(()->{
                    if(meta("device")!=null||scalar("SELECT 1 FROM items LIMIT 1")!=null)throw new IOException();
                    KeyGenerator generator=KeyGenerator.getInstance("AES","AndroidKeyStore");
                    generator.init(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
                        .setKeySize(256).setBlockModes("GCM").setEncryptionPaddings("NoPadding").build());
                    SecretKey wrapping=generator.generateKey();
                    String wrapped=Base64.getEncoder().encodeToString(seal(wrapping,device,raw));
                    if(!Arrays.equals(raw,open((SecretKey)keys.getKey(ALIAS,null),device,Base64.getDecoder().decode(wrapped))))throw new IOException();
                    set("device",device);
                    set("wrapped",wrapped);
                });
            }else{
                device=existing;
                key=new SecretKeySpec(open((SecretKey)keys.getKey(ALIAS,null),device,Base64.getDecoder().decode(meta("wrapped"))),"AES");
            }
        }catch(Exception e){db.close();throw e;}
    }
    public synchronized void close(){db.close();}
    public String device(){return device;}

    // Keep individual cursor windows small even for very long entries.
    private String read(String id) throws Exception {
        ByteArrayOutputStream bytes=new ByteArrayOutputStream();
        int n;
        do{
            try(Cursor c=db.rawQuery("SELECT substr(body,?,262144) FROM items WHERE id=? AND done<>2",new String[]{""+(bytes.size()+1),id})){
                if(!c.moveToFirst())throw new IOException();
                byte[] part=c.getBlob(0);
                n=part.length;
                bytes.write(part);
            }
        }while(n==262144);
        byte[] raw=open(key,id,bytes.toByteArray());
        if(raw[0]==1)raw=Link.unpack(Arrays.copyOfRange(raw,1,raw.length));
        return new String(raw,UTF_8);
    }
    private static String id(String raw) throws Exception {
        String canonical=UUID.fromString(raw).toString().toUpperCase(Locale.ROOT);
        if(!canonical.equalsIgnoreCase(raw))throw new IOException();
        return canonical;
    }
    private static long stamp(JSONObject e) throws Exception {
        double seconds=e.getDouble("updated");
        if(!(e.get("updated") instanceof Number)||!(Math.abs(seconds)<1e11))throw new IOException();
        return (long)Math.copySign(Math.floor(Math.abs(seconds)*1000+0.5),seconds);
    }
    private static String revision(JSONObject e) throws Exception {
        return e.has("revision")?id(e.getString("revision")):"";
    }
    private void erase(String id,String origin){
        if(!"2".equals(scalar("SELECT done FROM items WHERE id=?",id)))
            db.execSQL("INSERT OR REPLACE INTO items(id,stamp,tag,done,origin,body) VALUES(?,0,'',2,?,X'')",new Object[]{id,origin});
    }
    private void put(JSONObject e,String origin,boolean edit) throws Exception {
        String id=id(e.getString("id")),kind=e.getString("kind"),rev=revision(e);
        int index=e.getInt("index");
        long stamp=stamp(e);
        if(!(e.get("index") instanceof Number)||index!=e.getDouble("index")||index<0||index>=kinds.getInt(kind)
            ||!(e.get("finished") instanceof Boolean))throw new IOException();
        JSONObject answers=e.getJSONObject("answers");
        for(Iterator<String> it=answers.keys();it.hasNext();)if(!(answers.get(it.next()) instanceof String))throw new IOException();
        String done=scalar("SELECT done FROM items WHERE id=?",id);
        if(done!=null){
            if(done.equals("2")){if(edit)throw new IOException();return;}
            JSONObject old=new JSONObject(read(id));
            if(stamp<stamp(old)||stamp==stamp(old)&&rev.compareTo(revision(old))<=0){
                if(edit)throw new IOException();
                return;
            }
        }
        String text=e.toString();
        byte[] raw=text.getBytes(UTF_8);
        if(raw.length>=1024&&raw.length<=Link.LIMIT){
            byte[] packed=Link.pack(raw);
            if(packed.length+1<raw.length){
                raw=new byte[packed.length+1];
                raw[0]=1;
                System.arraycopy(packed,0,raw,1,packed.length);
            }
        }
        db.execSQL("INSERT OR REPLACE INTO items(id,stamp,tag,done,origin,body) VALUES(?,?,?,?,?,?)",
            new Object[]{id,stamp,tag(kind),e.getBoolean("finished")?1:0,origin,seal(key,id,raw)});
        if(!edit&&origin.isEmpty()&&!text.equals(read(id)))throw new IOException();
    }
    synchronized Object request(JSONObject msg) throws Exception {
        String op=msg.getString("op");
        if(op.equals("init")){
            kinds=msg.getJSONObject("kinds");
            if(msg.has("legacy"))transaction(()->{
                JSONObject legacy=msg.getJSONObject("legacy");
                if(legacy.getInt("version")!=1)throw new IOException();
                JSONArray entries=legacy.getJSONArray("entries"),deleted=legacy.getJSONArray("deleted");
                for(int i=0;i<entries.length();i++)put(entries.getJSONObject(i),"",false);
                for(int i=0;i<deleted.length();i++)erase(id(deleted.getString(i)),"");
            });
            return true;
        }
        if(kinds==null)throw new IOException();
        switch(op){
            case "summary":
                JSONObject summary=new JSONObject();
                for(Iterator<String> it=kinds.keys();it.hasNext();){
                    String kind=it.next(),tag=tag(kind);
                    JSONObject info=new JSONObject();
                    try(Cursor c=db.rawQuery("SELECT COUNT(*),MAX(stamp) FROM items WHERE tag=?",new String[]{tag})){
                        c.moveToFirst();
                        info.put("count",c.getInt(0)).put("latest",c.getLong(1));
                    }
                    String draft=scalar("SELECT id FROM items WHERE tag=? AND done=0 ORDER BY stamp DESC,id LIMIT 1",tag);
                    if(draft!=null)info.put("draft",new JSONObject(read(draft)));
                    summary.put(kind,info);
                }
                return summary;
            case "page":
                JSONArray rows=new JSONArray();
                try(Cursor c=db.rawQuery("SELECT id FROM items WHERE tag=? ORDER BY stamp DESC,id LIMIT 25 OFFSET ?",
                        new String[]{tag(msg.getString("kind")),""+msg.getInt("offset")})){
                    while(c.moveToNext())rows.put(new JSONObject(read(c.getString(0))));
                }
                return rows;
            case "put":transaction(()->put(msg.getJSONObject("entry"),"",true));return true;
            case "delete":transaction(()->erase(id(msg.getString("id")),""));return true;
            default:throw new IOException();
        }
    }
    public synchronized long cursor(String peer){
        String seq=meta("peer:"+peer);
        return seq==null?0:Long.parseLong(seq);
    }
    public synchronized String page(long after,String peer) throws Exception {
        StringBuilder lines=new StringBuilder();
        int size=0;
        try(Cursor c=db.rawQuery("SELECT id,seq,done FROM items WHERE seq>? AND origin<>? ORDER BY seq LIMIT 64",new String[]{""+after,peer})){
            while(c.moveToNext()){
                String id=c.getString(0);
                String line=c.getInt(2)==2?"-"+id:read(id);
                size+=line.getBytes(UTF_8).length+1;
                if(lines.length()>0&&size>262144)break;
                after=c.getLong(1);
                lines.append('\n').append(line);
            }
        }
        return lines.length()==0?"end":Long.toString(after)+lines;
    }
    public synchronized void apply(String text,String peer) throws Exception {
        String[] lines=text.split("\n",66);
        long seq=Long.parseLong(lines[0]);
        if(lines.length<2||lines.length>65)throw new IOException();
        transaction(()->{
            if(seq<=cursor(peer))throw new IOException();
            for(int i=1;i<lines.length;i++){
                String line=lines[i];
                if(line.startsWith("-"))erase(id(line.substring(1)),peer);
                else put(new JSONObject(line),peer,false);
            }
            set("peer:"+peer,Long.toString(seq));
        });
    }
}
