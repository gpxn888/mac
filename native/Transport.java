package local.palmdesk.client;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.net.*;
import java.security.*;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;
import javax.net.ssl.*;
import org.json.JSONObject;

/** USB provisions an exact TLS certificate pin and a revocable network grant. */
final class Transport {
 static final String USB="http://127.0.0.1:18995", KEY="palmdesk.link.v1";
 final String endpoint;
 final SSLSocketFactory factory;
 final String pin;
 Transport(){endpoint=USB;factory=null;pin=null;}
 Transport(String host,int port,String fingerprint)throws Exception{
  if(!host.matches("[a-zA-Z0-9.-]{1,253}")||port<1||port>65535||!fingerprint.matches("[a-f0-9]{64}"))
   throw new IllegalArgumentException();
  endpoint="https://"+host+":"+port;pin=fingerprint;
  X509TrustManager trust=new X509TrustManager(){
   public X509Certificate[] getAcceptedIssuers(){return new X509Certificate[0];}
   public void checkClientTrusted(X509Certificate[] c,String auth)throws CertificateException{throw new CertificateException();}
   public void checkServerTrusted(X509Certificate[] c,String auth)throws CertificateException{
    if(c==null||c.length==0||!matches(c[0]))throw new CertificateException("Host changed");
    c[0].checkValidity();
   }
  };
  SSLContext context=SSLContext.getInstance("TLS");
  context.init(null,new TrustManager[]{trust},null);factory=context.getSocketFactory();
 }
 private boolean matches(java.security.cert.Certificate c){
  try{
   StringBuilder hex=new StringBuilder();
   for(byte b:MessageDigest.getInstance("SHA-256").digest(c.getEncoded()))hex.append(String.format(java.util.Locale.ROOT,"%02x",b&255));
   return hex.toString().equals(pin);
  }catch(Exception e){return false;}
 }
 HttpURLConnection open()throws Exception{
  HttpURLConnection h=(HttpURLConnection)new URL(endpoint+"/api").openConnection(Proxy.NO_PROXY);
  if(factory!=null){
   HttpsURLConnection tls=(HttpsURLConnection)h;
   tls.setSSLSocketFactory(factory);
   tls.setHostnameVerifier((host,session)->{
    try{return host.equalsIgnoreCase(tls.getURL().getHost())&&matches(session.getPeerCertificates()[0]);}
    catch(Exception e){return false;}
   });
  }
  return h;
 }
 private static Key key()throws Exception{
  KeyStore store=KeyStore.getInstance("AndroidKeyStore");store.load(null);
  if(store.containsAlias(KEY))return store.getKey(KEY,null);
  KeyGenerator gen=KeyGenerator.getInstance("AES","AndroidKeyStore");
  gen.init(new KeyGenParameterSpec.Builder(KEY,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
  return gen.generateKey();
 }
 static void save(Context c,JSONObject data)throws Exception{
  SharedPreferences prefs=c.getSharedPreferences(KEY,0);
  prefs.edit().clear().apply();
  if(data==null)return;
  Cipher box=Cipher.getInstance("AES/GCM/NoPadding");box.init(Cipher.ENCRYPT_MODE,key());
  byte[] bytes=box.doFinal(data.toString().getBytes("UTF-8"));
  prefs.edit().putString("iv",Base64.encodeToString(box.getIV(),2)).putString("data",Base64.encodeToString(bytes,2)).apply();
 }
 static JSONObject load(Context c){
  SharedPreferences prefs=c.getSharedPreferences(KEY,0);
  if(!prefs.contains("data"))return null;
  try{
   Cipher box=Cipher.getInstance("AES/GCM/NoPadding");
   box.init(Cipher.DECRYPT_MODE,key(),new GCMParameterSpec(128,Base64.decode(prefs.getString("iv",""),2)));
   return new JSONObject(new String(box.doFinal(Base64.decode(prefs.getString("data",""),2)),"UTF-8"));
  }catch(Exception e){return null;}
 }
}
