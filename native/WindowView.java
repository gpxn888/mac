package local.palmdesk.client;

import android.graphics.*;
import android.media.*;
import android.view.*;
import android.os.*;
import org.json.*;
import java.io.*;
import java.net.*;
import java.nio.*;
import java.util.concurrent.atomic.AtomicBoolean;

final class WindowView extends TextureView implements TextureView.SurfaceTextureListener {
 final Main host;
 volatile int revision;
 volatile HttpURLConnection active;
 String stamp="",resolution="";
 int width,height,sourceWidth,sourceHeight;
 float left,top,zoom=1,scale;
 float downX,downY,oldLeft,oldTop,pinch,centerX,centerY;
 long since,lastScroll;
 int sentX,sentY;
 boolean scrolling;
 boolean multi,drag,reverseClick,ready;
 String downStamp;
 JSONArray path;
 int retries;
 boolean noHEVC;
 final java.util.concurrent.atomic.AtomicInteger delay=new java.util.concurrent.atomic.AtomicInteger(-1);
 int feedback(){return delay.getAndSet(-1);}
 boolean supportsHEVC(){
  if(noHEVC)return false;
  try{
   for(MediaCodecInfo codec:new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()){
    if(codec.isEncoder()||Build.VERSION.SDK_INT>=29&&!codec.isHardwareAccelerated())continue;
    for(String type:codec.getSupportedTypes())if(type.equalsIgnoreCase("video/hevc"))return true;
   }
  }catch(Exception ignored){}
  return false;
 }
 final TextTools text;
 int sizeMode=2; // -1 for manual zoom or a focused region
 WindowView(Main h){
  super(h);host=h;text=new TextTools(this);setOpaque(false);setSurfaceTextureListener(this);
 }
 @Override public boolean onCheckIsTextEditor(){return text!=null&&text.active();}
 @Override public android.view.inputmethod.InputConnection onCreateInputConnection(android.view.inputmethod.EditorInfo info){return text.connect(info);}
 @Override public boolean onKeyDown(int code,KeyEvent event){
  if(text.active()&&code!=KeyEvent.KEYCODE_BACK&&!event.isCtrlPressed()&&!event.isAltPressed()&&
     (event.isPrintingKey()||code==KeyEvent.KEYCODE_SPACE||code==KeyEvent.KEYCODE_DEL||code==KeyEvent.KEYCODE_ENTER)){
   return text.new RemoteConnection(text.focus).sendKeyEvent(event);
  }
  return super.onKeyDown(code,event);
 }
 @Override public boolean onKeyPreIme(int code,KeyEvent e){
  if(code==KeyEvent.KEYCODE_BACK&&e.getAction()==KeyEvent.ACTION_UP)text.close();
  return super.onKeyPreIme(code,e);
 }
 public void onSurfaceTextureAvailable(SurfaceTexture t,int w,int h){layoutImage();start();}
 public void onSurfaceTextureSizeChanged(SurfaceTexture t,int w,int h){layoutImage();}
 public boolean onSurfaceTextureDestroyed(SurfaceTexture t){stop();return true;}
 public void onSurfaceTextureUpdated(SurfaceTexture t){}
 void stop(){
  text.close();host.stopInput();revision++;ready=false;
  HttpURLConnection h=active;active=null;
  if(h!=null)new Thread(h::disconnect).start();
 }
 void update(JSONObject d){
  if(stamp.equals(d.optString("stamp")))return;
  stop();stamp=d.optString("stamp");width=d.optInt("width");height=d.optInt("height");
  if(sizeMode<0)sizeMode=2;
  // Keep the previous frame's transform until the new decoder has a frame.
  sourceWidth=sourceHeight=0;zoom=1;retries=0;start();
 }
 int expandedHeight;
 boolean keyboardOpen(){
  return host.keyboardVisible || (text.active() && expandedHeight-getHeight()>host.dp(95));
 }
 @Override protected void onSizeChanged(int w,int h,int oldW,int oldH){
  super.onSizeChanged(w,h,oldW,oldH);
  if(oldW!=w||!text.active())expandedHeight=h;
  else expandedHeight=Math.max(h,expandedHeight);
  layoutImage();
 }
 void viewSize(int option){
  text.keepOverview=option==2&&keyboardOpen();
  sizeMode=option;
  layoutImage();
 }
 void layoutImage(){
  if(width<=0||height<=0||getWidth()==0||getHeight()==0)return;
  float fit=Math.min(getWidth()/(float)width,getHeight()/(float)height);
  // Recompute pixel scale from the current viewport after rotation or a relayout.
  if(sizeMode>=0&&sourceWidth>0&&sourceHeight>0){
   float pixel=Math.min(sourceWidth/(float)width,sourceHeight/(float)height);
   float target=sizeMode==0?pixel:sizeMode==1?Math.min(fit,pixel*2):sizeMode==3?Math.max(getWidth()/(float)width,getHeight()/(float)height):fit;
   zoom=target/fit;
  }
  boolean editing=text.active()&&keyboardOpen()&&!text.keepOverview;
  if(editing&&sizeMode==2){
   float fill=Math.max(getWidth()/(float)width,getHeight()/(float)height);
   zoom=Math.max(1,Math.min(5,fill/fit));
  }
  scale=fit*zoom;
  left=(getWidth()-width*scale)/2;top=(getHeight()-height*scale)/2;
  if(editing){
   if(height*scale>getHeight())top=getHeight()*.55f-text.anchor*height*scale;
   if(width*scale>getWidth())left=getWidth()*.5f-text.anchorX*width*scale;
  }
  transform();
 }
 float bound(float x,float delta){return delta>=0?delta/2:Math.max(delta,Math.min(0,x));}
 void transform(){
  if(host.fitButton!=null&&host.live==this)host.fitButton.setText(zoom>1.01f?"全览":"铺满");
  left=bound(left,getWidth()-width*scale);top=bound(top,getHeight()-height*scale);
  Matrix m=new Matrix();m.setScale(width*scale/getWidth(),height*scale/getHeight());m.postTranslate(left,top);setTransform(m);
 }
 void region(JSONObject box){
  if(getWidth()==0||width==0)return;
  sizeMode=-1;zoom=1;layoutImage();
  float fit=scale,portion=(float)box.optDouble("w",1);
  zoom=Math.max(1,Math.min(6,getWidth()/(width*portion*fit)));
  scale=fit*zoom;
  left=-(float)box.optDouble("x")*width*scale;
  top=-(float)box.optDouble("y")*height*scale;
  transform();
 }
 void focus(float fraction){
  if(width==0||getWidth()==0)return;
  sizeMode=-1;zoom=1;layoutImage();
  if(fraction<0){sizeMode=2;return;}
  float fit=scale;
  zoom=Math.max(1.5f,Math.min(5,Math.max(host.dp(1),getWidth()/(width*.60f))/fit));
  scale=fit*zoom;left=(getWidth()-width*scale)*fraction;top=0;transform();
 }
 JSONObject point(float x,float y){
  return Main.obj("x",Math.min(1,Math.max(0,(x-left)/(width*scale))),"y",Math.min(1,Math.max(0,(y-top)/(height*scale))));
 }
 @Override public boolean onTouchEvent(MotionEvent e){
  if(!ready||scale<=0)return true;
  float x=e.getX(),y=e.getY();
  int a=e.getActionMasked();
  if(a==MotionEvent.ACTION_CANCEL){text.cancel();return true;}
  if(a==MotionEvent.ACTION_DOWN){
   scrolling=false;sentX=sentY=0;lastScroll=0;
   multi=false;downStamp=stamp;downX=x;downY=y;oldLeft=left;oldTop=top;
   since=e.getEventTime();path=new JSONArray();
   if(x<left||x>left+width*scale||y<top||y>top+height*scale)downStamp=null;
   text.down();
  }else if(e.getPointerCount()>1){
   text.cancel();
   float dx=x-e.getX(1),dy=y-e.getY(1),distance=(float)Math.hypot(dx,dy);
   x-=dx/2;y-=dy/2;
   if(!multi||a==MotionEvent.ACTION_POINTER_DOWN){pinch=distance;centerX=x;centerY=y;multi=true;}
   else if(a==MotionEvent.ACTION_MOVE&&pinch>1){
    sizeMode=-1;
    float next=Math.max(.08f,Math.min(8,zoom*distance/pinch)),ratio=next/zoom;
    left=x-(centerX-left)*ratio;top=y-(centerY-top)*ratio;
    scale*=ratio;zoom=next;pinch=distance;centerX=x;centerY=y;transform();
   }
  }else if(!multi&&stamp.equals(downStamp)){
   if(text.gesture(e,x,y))return true;
   float dx=x-downX,dy=y-downY;
   if(!drag&&(!multi&&e.getPointerCount()==1)&&(scrolling||Math.hypot(dx,dy)>=host.dp(8))&&
      (a==MotionEvent.ACTION_MOVE||a==MotionEvent.ACTION_UP)){
    scrolling=true;
    if(a==MotionEvent.ACTION_UP||e.getEventTime()-lastScroll>=24){
     int sx=Math.round(dx/scale),sy=Math.round(dy/scale);
     if(sx!=sentX||sy!=sentY){
      try{host.touch(point(downX,downY).put("kind","scroll").put("dx",sx-sentX).put("dy",sy-sentY));}
      catch(JSONException ignored){}
      sentX=sx;sentY=sy;lastScroll=e.getEventTime();
     }
    }
    return true;
   }
   if(a==MotionEvent.ACTION_MOVE){
    if(drag&&path.length()<46)path.put(point(x,y));

   }else if(a==MotionEvent.ACTION_UP){
    JSONObject target=point(downX,downY);
    try{
     if(Math.hypot(dx,dy)<host.dp(8))target.put("kind",e.getEventTime()-since>480?"right":reverseClick?"double":"tap");
     else if(drag)target.put("kind","drag").put("path",path.put(point(x,y)));
     else return true;
     if("tap".equals(target.optString("kind"))||"double".equals(target.optString("kind")))text.tap(target);else host.touch(target);
    }catch(JSONException ignored){}
   }
  }
  return true;
 }
 void start(){
  if(!isAvailable()||stamp.isEmpty()||!host.running)return;
  int ver=++revision;
  String token=host.token;
  JSONObject q=Main.obj("cmd","video","id",host.id,"profile",host.profile,"stamp",stamp,"adaptive",true,"hevc",supportsHEVC());
  Surface surface=new Surface(getSurfaceTexture());
  new Thread(()->{
   HttpURLConnection h=null;
   try{
    h=host.connection(token);
    if(ver!=revision)return;
    active=h;h.setReadTimeout(0);
    try(OutputStream out=h.getOutputStream()){out.write(q.toString().getBytes("UTF-8"));}
    try(DataInputStream in=new DataInputStream(new BufferedInputStream(h.getInputStream()))){
     decode(in,surface,ver);
    }
   }catch(Exception ex){android.util.Log.w("PalmLive",ex.getClass().getSimpleName());}
   finally{
    if(h!=null)h.disconnect();
    surface.release();
    post(()->{if(revision==ver){
     ready=false;
     if(q.optBoolean("hevc"))noHEVC=true;
     if(++retries<=2)postDelayed(()->{if(revision==ver)start();},650);
     else host.liveStatus("视频中断 · 轻点重连");
    }});
   }
  },"PalmVideo").start();
 }
 void decode(DataInputStream in,Surface surface,int ver)throws Exception{
  int rawW=in.readInt(),rawH=in.readInt();
  boolean timed=(rawH&65536)!=0,hevc=(rawW&65536)!=0;
  int w=rawW&65535,h=rawH&65535;
  String mime=hevc?"video/hevc":"video/avc";
  if(w<16||h<16||w>4096||h>4096)throw new IOException();
  MediaFormat fmt=MediaFormat.createVideoFormat(mime,w,h);
  fmt.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE,4194304);
  if(Build.VERSION.SDK_INT>=30)fmt.setInteger("low-latency",1);
  MediaCodec decoder=MediaCodec.createDecoderByType(mime);
  AtomicBoolean alive=new AtomicBoolean(true);
  Thread drain=new Thread(()->{
   MediaCodec.BufferInfo info=new MediaCodec.BufferInfo();boolean first=true;
   try{while(alive.get()&&revision==ver){
    int index=decoder.dequeueOutputBuffer(info,20000);
    if(index>=0){
     // Decode references in order, present only the freshest available output.
     for(int k=0;k<6;k++){
      int newer=decoder.dequeueOutputBuffer(info,0);
      if(newer<0)break;
      decoder.releaseOutputBuffer(index,false);index=newer;
     }
     decoder.releaseOutputBuffer(index,true);
     if(first){
      first=false;post(()->{if(revision==ver){sourceWidth=w;sourceHeight=h;layoutImage();ready=true;retries=0;resolution=w+" × "+h+(hevc?" HEVC":"");host.liveStatus(resolution);}});
     }
    }
   }}catch(IllegalStateException ex){if(revision==ver&&active!=null)active.disconnect();}
  });
  try{
   decoder.configure(fmt,surface,null,0);decoder.start();drain.start();
   long floor=Long.MAX_VALUE;
   while(revision==ver){
    int n=in.readInt();if(n<=0||n>8388608)throw new IOException();
    long stamp=timed?in.readLong():0;
    byte[] data=new byte[n];in.readFully(data);
    if(timed&&revision==ver){
     long gap=SystemClock.elapsedRealtime()-stamp;
     floor=Math.min(gap,floor);
     int extra=(int)Math.min(10000,gap-floor);
     delay.accumulateAndGet(extra,Math::max);
    }
    int index=decoder.dequeueInputBuffer(1000000);
    if(index<0)throw new IOException();
    ByteBuffer b=decoder.getInputBuffer(index);b.clear();b.put(data);
    decoder.queueInputBuffer(index,0,n,System.nanoTime()/1000,0);
   }
  }finally{alive.set(false);drain.join();decoder.release();}
 }
}
