package local.palmdesk.client;

import java.net.*;
import javax.net.ssl.SSLSocket;
import java.io.*;
import java.util.concurrent.*;
import android.os.SystemClock;
import org.json.JSONObject;

/** Pinned HTTP/1.1 pipeline. A single writer preserves gesture order without
 * waiting for round trips. Failed requests are never replayed. */
final class InputLink {
 final Main host;
 final Transport route;
 final String auth;
 final WindowView view;
 final int revision;
 final BlockingQueue<Main.Input> outgoing=new ArrayBlockingQueue<>(32);
 final BlockingQueue<Main.Input> pending=new ArrayBlockingQueue<>(48);
 final Main.Input ping;
 volatile boolean closed;
 volatile SSLSocket socket;
 volatile long rtt;
 final Thread writer;
 InputLink(Main h,WindowView v){
  host=h;route=h.transport;auth=h.token;view=v;revision=v.revision;
  ping=new Main.Input(v,Main.obj("cmd","probe"),null);
  writer=new Thread(this::run,"PalmInput");
  writer.start();
 }
 synchronized boolean offer(Main.Input action){
  return !closed&&outgoing.offer(action);
 }
 synchronized void close(){
  if(closed)return;
  closed=true;writer.interrupt();
  SSLSocket s=socket;
  if(s!=null)new Thread(()->{try{s.close();}catch(IOException ignored){}}).start();
  Main.Input a;
  while((a=pending.poll())!=null)fail(a);
  while((a=outgoing.poll())!=null)fail(a);
 }
 void fail(Main.Input a){
  if(a!=ping)finish(a,Main.obj("error","触控中断，请确认操作结果"));
 }
 void finish(Main.Input action,JSONObject result){
  host.handler.post(()->{
   if(host.live!=view||view.revision!=revision||!host.running)return;
   if(action.done!=null)action.done.accept(result);
   else if(result.has("error"))host.toast(result.optString("error"));
  });
 }
 void run(){
  try{
   URL url=new URL(route.endpoint);
   Socket raw=new Socket();
   raw.connect(new InetSocketAddress(url.getHost(),url.getPort()),3500);
   raw.setTcpNoDelay(true);
   try(SSLSocket s=(SSLSocket)route.factory.createSocket(raw,url.getHost(),url.getPort(),true)){
    socket=s;if(closed)return;
    s.setSoTimeout(12000);s.startHandshake();
    new Thread(()->receive(s),"PalmAcks").start();
    OutputStream out=s.getOutputStream();
    boolean first=true;
    while(!closed){
     Main.Input a=first?ping:outgoing.poll(4,TimeUnit.SECONDS);
     first=false;if(a==null)a=ping;
     if(a!=ping&&SystemClock.elapsedRealtime()-a.created>600){fail(a);continue;}
     byte[] body=a.data.toString().getBytes("UTF-8");
     String head="POST /api HTTP/1.1\r\nHost: "+url.getAuthority()+"\r\nOrigin: "+Transport.USB+
      "\r\nAuthorization: Bearer "+auth+"\r\nContent-Type: application/json\r\nContent-Length: "+body.length+"\r\n\r\n";
     synchronized(this){
      if(closed||!pending.offer(a)){fail(a);return;}
      if(a==ping)a.sent=SystemClock.elapsedRealtime();
     }
     out.write(head.getBytes("US-ASCII"));out.write(body);out.flush();
    }
   }
  }catch(Exception ignored){}finally{close();}
 }
 void receive(SSLSocket s){
  try{
   DataInputStream input=new DataInputStream(new BufferedInputStream(s.getInputStream()));
   while(!closed){
    String status=input.readLine();
    if(status==null||!status.startsWith("HTTP/1.1 200 "))return;
    int length=-1;
    for(String line;(line=input.readLine())!=null&&!line.isEmpty();){
     if(line.regionMatches(true,0,"Content-Length:",0,15))length=Integer.parseInt(line.substring(15).trim());
    }
    if(length<0||length>300000)return;
    byte[] buf=new byte[length];input.readFully(buf);
    JSONObject result=new JSONObject(new String(buf,"UTF-8"));
    Main.Input a=pending.remove();
    if(a==ping)rtt=SystemClock.elapsedRealtime()-a.sent;
    else finish(a,result);
   }
  }catch(Exception ignored){}finally{close();}
 }
}
