package local.palmdesk.client;

import java.io.*;
import java.net.*;
import org.json.JSONObject;

/** Signalling uses the already authenticated relay. The only forwarded
 * service is the pinned TLS endpoint, even on a direct connection. */
final class Peer implements Closeable {
 final Process child;
 final BufferedReader reader;
 final OutputStream writer;
 Peer(Main main)throws Exception{
  File binary=new File(main.getApplicationInfo().nativeLibraryDir,"libpalmlink.so");
  child=new ProcessBuilder(binary.getAbsolutePath()).start();
  reader=new BufferedReader(new InputStreamReader(child.getInputStream(),"UTF-8"));
  writer=child.getOutputStream();
 }
 void send(JSONObject data)throws Exception{
  writer.write((data.toString()+"\n").getBytes("UTF-8"));writer.flush();
 }
 String read(int timeout)throws Exception{
  long until=android.os.SystemClock.elapsedRealtime()+timeout;
  while(!reader.ready()){
   if(!child.isAlive()||android.os.SystemClock.elapsedRealtime()>=until)throw new IOException();
   Thread.sleep(30);
  }
  String line=reader.readLine();
  if(line==null)throw new IOException();
  return line;
 }
 Transport connect(Main main,Transport relay,String auth)throws Exception{
  InetAddress ip=InetAddress.getByName(new URL(relay.endpoint).getHost());
  try(DatagramSocket socket=new DatagramSocket()){
   socket.connect(ip,18996);
   send(Main.obj("address",socket.getLocalAddress().getHostAddress(),"stun",ip.getHostAddress()));
  }
  JSONObject offer=new JSONObject(read(4500));
  JSONObject sig=main.post(relay,Main.obj("cmd","peer","offer",offer),auth);
  send(sig.getJSONObject("answer"));
  Transport direct=new Transport("127.0.0.1",Integer.parseInt(read(8000)),relay.pin);
  if(!main.post(direct,Main.obj("cmd","probe"),auth).optBoolean("ok"))throw new IOException();
  return direct;
 }
 public void close(){
  child.destroy();
  try{writer.close();reader.close();}catch(IOException ignored){}
 }
}
