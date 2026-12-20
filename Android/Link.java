package org.daisyjournal.daisy;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.io.*;
import java.util.Arrays;
import java.util.zip.*;
import java.util.UUID;
import java.util.Base64;
import java.net.*;
import java.security.SecureRandom;
import static java.nio.charset.StandardCharsets.UTF_8;

final class Link {
    static final int LIMIT = 8*1024*1024;
    interface Store {
        String device();
        long cursor(String peer) throws Exception;
        String page(long after,String peer) throws Exception;
        void apply(String text,String peer) throws Exception;
    }
    static void exchange(Socket socket, String code, Store diary) throws Exception {
        String[] parts = code.split("[:/]",-1);
        if(parts.length!=3 || !parts[2].matches("[a-zA-Z0-9_-]{22}")) throw new IOException();
        String[] fields = parts[0].split("\\.",-1);
        if(fields.length!=4) throw new IOException();
        byte[] address = new byte[4];
        for(int i=0;i<4;i++){
            int n = Integer.parseInt(fields[i]);
            if(n<0 || n>255 || !Integer.toString(n).equals(fields[i])) throw new IOException();
            address[i]=(byte)n;
        }
        InetAddress ip = InetAddress.getByAddress(address);
        int port = Integer.parseInt(parts[1]);
        if(!ip.isSiteLocalAddress() || port<1024 || port>65535) throw new IOException();
        transfer(socket,ip,port,Base64.getUrlDecoder().decode(parts[2]),diary);
    }
    private final DataOutputStream out;
    private final DataInputStream in;
    private final SecretKeySpec key;
    private final SecureRandom random=new SecureRandom();
    private byte[] token=new byte[0];
    private int sent,received;

    private Link(Socket socket,byte[] raw) throws IOException {
        key=new SecretKeySpec(raw,"AES");
        out=new DataOutputStream(socket.getOutputStream());
        in=new DataInputStream(socket.getInputStream());
    }
    static byte[] pack(byte[] raw) throws IOException {
        if(raw.length>LIMIT)throw new IOException();
        ByteArrayOutputStream packed=new ByteArrayOutputStream();
        new DataOutputStream(packed).writeInt(raw.length);
        try(DeflaterOutputStream z=new DeflaterOutputStream(packed)){z.write(raw);}
        return packed.toByteArray();
    }
    private void write(String text) throws Exception {
        byte[] packed=pack(text.getBytes(UTF_8));
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
        byte[] nonce=new byte[12];
        random.nextBytes(nonce);
        cipher.init(Cipher.ENCRYPT_MODE,key,new GCMParameterSpec(128,nonce));
        cipher.updateAAD(("daisy2/in/"+sent++).getBytes(UTF_8));
        if(token.length==0)token=nonce;else cipher.updateAAD(token);
        byte[] payload=cipher.doFinal(packed);
        out.writeInt(payload.length+12);
        out.write(nonce);
        out.write(payload);
        out.flush();
    }
    private String read() throws Exception {
        int n=in.readInt();
        if(n<28||n>LIMIT+65536)throw new IOException();
        byte[] packet=new byte[n];
        in.readFully(packet);
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE,key,new GCMParameterSpec(128,Arrays.copyOf(packet,12)));
        cipher.updateAAD(("daisy2/out/"+received++).getBytes(UTF_8));
        cipher.updateAAD(token);
        return new String(unpack(cipher.doFinal(packet,12,n-12)),UTF_8);
    }
    static byte[] unpack(byte[] packed) throws IOException {
        DataInputStream data=new DataInputStream(new ByteArrayInputStream(packed));
        int size=data.readInt();
        if(size<1||size>LIMIT)throw new IOException();
        byte[] raw=new byte[size];
        try(DataInputStream z=new DataInputStream(new InflaterInputStream(data))){
            z.readFully(raw);
            if(z.read()!=-1)throw new IOException();
        }
        return raw;
    }

    static void transfer(Socket socket, InetAddress ip, int port, byte[] raw, Store store) throws Exception {
        socket.connect(new InetSocketAddress(ip,port),10000);
        socket.setSoTimeout(30000);
        Link link=new Link(socket,raw);
        link.write(store.device());
        String[] parts=link.read().split(":",-1);
        String peer=parts[0];
        if(parts.length!=2||!UUID.fromString(peer).toString().equalsIgnoreCase(peer)||peer.equals(store.device()))throw new IOException();
        long after=Long.parseLong(parts[1]);
        if(after<0)throw new IOException();
        link.write(Long.toString(store.cursor(peer)));
        while(true){
            String page=store.page(after,peer);
            link.write(page);
            if(page.equals("end"))break;
            after=Long.parseLong(page.substring(0,page.indexOf('\n')));
        }
        while(true){
            String page=link.read();
            if(page.equals("end"))break;
            if(socket.isClosed())throw new IOException();
            store.apply(page,peer);
        }
        link.write("ok");
    }
}
