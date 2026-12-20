package org.daisyjournal.daisy;
import java.net.*;
import java.util.Base64;
import java.io.*;
public final class Guest implements Link.Store {
    private boolean received;
    public String device(){return "3693F3BD-393D-4FD5-BEE3-54542CC70C92";}
    public long cursor(String peer){return 0;}
    public String page(long after,String peer){
        return after>0?"end":"1\n{\"id\":\"0E03F671-E200-4C71-B81A-AC360B9871E7\",\"kind\":\"diary\",\"index\":0,\"updated\":700000000,\"finished\":false,\"answers\":{\"event\":\"Апрель\"}}";
    }
    public void apply(String text,String peer){
        received=text.endsWith("\n-16C34DA6-F0EC-449C-86CF-18B670F816EF");
    }
    public static void main(String[] args) throws Exception {
        String[] parts=new BufferedReader(new InputStreamReader(System.in)).readLine().split("[:/]");
        if(!"127.0.0.1".equals(parts[0]))throw new IOException();
        try(Socket s=new Socket()){
            Guest store=new Guest();
            Link.transfer(s,InetAddress.getByName("127.0.0.1"),Integer.parseInt(parts[1]),Base64.getUrlDecoder().decode(parts[2]),store);
            if(!store.received)throw new IOException();
            System.out.println("OK · Java guest received deletion");
        }
    }
}
