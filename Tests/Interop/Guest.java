package org.daisyjournal.daisy;
import java.net.*;
import java.util.Base64;
import java.io.*;
public final class Guest {
    public static void main(String[] args) throws Exception {
        String[] parts=new BufferedReader(new InputStreamReader(System.in)).readLine().split("[:/]");
        if(!"127.0.0.1".equals(parts[0])) throw new IOException();
        try(Socket s=new Socket()){
            String response=Link.transfer(s,InetAddress.getByName("127.0.0.1"),Integer.parseInt(parts[1]),
                Base64.getUrlDecoder().decode(parts[2]),"{\"version\":1,\"deleted\":[],\"entries\":[{\"id\":\"0E03F671-E200-4C71-B81A-AC360B9871E7\",\"kind\":\"diary\",\"index\":0,\"updated\":700000000,\"finished\":false,\"answers\":{\"event\":\"Апрель\"}}]}");
            if(!response.contains("16C34DA6-F0EC-449C-86CF-18B670F816EF")) throw new IOException();
            System.out.println("OK · Android guest received a test diary");
        }
    }
}
