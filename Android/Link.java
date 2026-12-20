package org.daisyjournal.daisy;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.io.*;
import java.util.Arrays;
import java.util.Base64;
import java.net.*;
import java.security.SecureRandom;
import static java.nio.charset.StandardCharsets.UTF_8;

final class Link {
    static final int LIMIT = 8*1024*1024;
    static String exchange(Socket socket, String code, String diary) throws Exception {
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
        return transfer(socket,ip,port,Base64.getUrlDecoder().decode(parts[2]),diary);
    }
    static String transfer(Socket socket, InetAddress ip, int port, byte[] raw, String diary) throws Exception {
        socket.connect(new InetSocketAddress(ip,port),10000);
        socket.setSoTimeout(15000);
        SecretKeySpec key = new SecretKeySpec(raw,"AES");
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        byte[] nonce = new byte[12];
        new SecureRandom().nextBytes(nonce);
        cipher.init(Cipher.ENCRYPT_MODE,key,new GCMParameterSpec(128,nonce));
        cipher.updateAAD("daisy1/in".getBytes(UTF_8));
        byte[] payload = cipher.doFinal(diary.getBytes(UTF_8));
        if(payload.length+12>LIMIT) throw new IOException();
        DataOutputStream out = new DataOutputStream(socket.getOutputStream());
        out.writeInt(payload.length+12);
        out.write(nonce);
        out.write(payload);
        out.flush();
        DataInputStream in = new DataInputStream(socket.getInputStream());
        int n = in.readInt();
        if(n<28||n>LIMIT) throw new IOException();
        byte[] packet = new byte[n];
        in.readFully(packet);
        cipher.init(Cipher.DECRYPT_MODE,key,new GCMParameterSpec(128,Arrays.copyOf(packet,12)));
        cipher.updateAAD("daisy1/out".getBytes(UTF_8));
        cipher.updateAAD(nonce);
        return new String(cipher.doFinal(packet,12,n-12),UTF_8);
    }
}
