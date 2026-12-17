package local.palmdesk.client;

import android.app.*;
import android.os.*;
import android.content.*;
import android.content.res.Configuration;
import android.graphics.*;
import android.graphics.drawable.*;
import android.view.*;
import android.widget.*;
import android.text.*;
import android.util.TypedValue;
import java.util.*;
import java.util.concurrent.*;
import java.net.*;
import java.io.*;
import org.json.*;

public class Main extends Activity {
 static final int BG=0xfff1f5f4,INK=0xff132d32,MUTED=0xff52696b,GREEN=0xff006954,SOFT=0xffd9f1e8,WHITE=0xffffffff,LINE=0xffe3ecea;
 static final String[] IDS={"com.deepseek.dsh","com.openai.codex","io.github.lee-xeo.claude-cage","com.tencent.xinWeChat","com.apple.systempreferences","com.citrolabs.ego.lite"};
 static final String[] NAMES={"DeepSeek","ChatGPT","Cage","微信","系统设置","ego lite"};
 Handler handler=new Handler(Looper.getMainLooper());
 ExecutorService worker=Executors.newSingleThreadExecutor();
 LinearLayout base,bar,body,nav,content,foot,stage;
 String selected="";
 ScrollView left,right;
 TextView title,status,tab;
 String token="",id="",name="",last="",dialogID="",skip="",fieldKey="",before="",pendingCode="";
 boolean running,waiting,showLeft,dirty,blocking;
 int epoch;
 JSONObject latest,field;
 EditText editor;
 AlertDialog alert;
 JSONArray apps;
 int dp(int n){return Math.round(getResources().getDisplayMetrics().density*n);}
 boolean wide(){return getResources().getConfiguration().screenWidthDp>=680;}
 LinearLayout box(boolean horizontal){
  LinearLayout l=new LinearLayout(this);l.setOrientation(horizontal?0:1);l.setGravity(horizontal?Gravity.CENTER_VERTICAL:Gravity.TOP);return l;
 }
 void pad(View v,int h,int y){v.setPadding(dp(h),dp(y),dp(h),dp(y));}
 void paint(View v,int c,int radius){
  GradientDrawable g=new GradientDrawable();g.setColor(c);g.setCornerRadius(dp(radius));v.setBackground(g);
 }
 void add(LinearLayout l,View v,int width,int height,float weight,int gap){
  LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(width,height,weight);
  if(l.getOrientation()==0)p.rightMargin=dp(gap);else p.bottomMargin=dp(gap);
  l.addView(v,p);
 }
 TextView label(String s,int sp,int color,boolean bold){
  TextView t=new TextView(this);t.setText(s);t.setTextSize(sp);t.setTextColor(color);t.setLineSpacing(dp(2),1.06f);
  if(bold)t.setTypeface(Typeface.DEFAULT_BOLD);return t;
 }
 Button button(String s,boolean active,View.OnClickListener listener){
  Button v=new Button(this);v.setAllCaps(false);v.setText(s);v.setTextSize(15);v.setTextColor(active?WHITE:INK);
  v.setMinWidth(0);v.setMinimumWidth(0);v.setMinHeight(dp(46));v.setMinimumHeight(dp(46));v.setStateListAnimator(null);
  GradientDrawable g=new GradientDrawable();g.setCornerRadius(dp(12));g.setColor(active?GREEN:WHITE);
  v.setBackground(new RippleDrawable(android.content.res.ColorStateList.valueOf(0x33008070),g,null));
  pad(v,13,9);v.setOnClickListener(listener);return v;
 }
 void toast(String s){Toast.makeText(this,s,Toast.LENGTH_SHORT).show();}
 Monitor monitor;Dashboard dashboard;boolean keyboardVisible;
 void setup(){
  base=box(false);base.setBackgroundColor(BG);setContentView(base);
  base.setOnApplyWindowInsetsListener((v,i)->{
   boolean visible=Build.VERSION.SDK_INT>=30?i.isVisible(WindowInsets.Type.ime()):i.getSystemWindowInsetBottom()>dp(92);
   if(visible!=keyboardVisible){
    keyboardVisible=visible;
    if(live!=null)live.post(()->{if(live!=null)live.layoutImage();});
   }
   v.setPadding(i.getSystemWindowInsetLeft(),i.getSystemWindowInsetTop(),i.getSystemWindowInsetRight(),i.getSystemWindowInsetBottom());return i;});
  bar=box(true);pad(bar,12,9);base.addView(bar,-1,-2);
  title=label("掌桌",20,INK,true);title.setSingleLine();title.setEllipsize(TextUtils.TruncateAt.END);
  status=label("连接中",12,GREEN,true);
  tab=button("应用",false,v->home());
  add(bar,tab,-2,-2,0,10);add(bar,title,0,-2,1,6);add(bar,status,-2,-2,0,9);
  bar.addView(button("刷新",false,v->{last="";skip="";if(id.isEmpty()){apps=null;home();}else sync();}));
  body=box(true);add(base,body,-1,0,1,0);
  stage=box(false);left=new ScrollView(this);right=new ScrollView(this);
  nav=box(false);content=box(false);left.addView(nav);right.addView(content);
  pad(nav,10,6);pad(content,14,8);
  add(body,left,dp(244),-1,0,0);add(body,stage,0,-1,1,0);
  add(stage,right,-1,0,1,0);foot=box(false);stage.addView(foot,-1,-2);
  left.setVisibility(View.GONE);tab.setVisibility(View.GONE);
 }
 @Override protected void onCreate(Bundle b){
  super.onCreate(b);network=Transport.load(this);monitor=new Monitor(this);dashboard=new Dashboard(this);setup();connect(getIntent());
 }
 @Override protected void onNewIntent(Intent i){super.onNewIntent(i);setIntent(i);if(!monitor.intent(i))connect(i);}
 void connect(Intent i){
  String code=i.getStringExtra("pair");i.removeExtra("pair");
  if(code!=null&&live!=null)releaseWindow();
  if(code!=null&&code.matches("[a-zA-Z0-9_-]{40,50}")){
   closeLink();retryLink=false;transport=new Transport();linkLabel="USB";profile="usb";
   ++epoch;token="";pendingCode=code;waiting=false;blocking=false;
   request(obj("code",code),d->{fastInput=d.optBoolean("fastInput");token=d.optString("token");monitor.attach(d.optBoolean("monitor"));pendingCode="";apps=null;icons.clear();
    network=d.optJSONObject("network");
    getSharedPreferences("route",0).edit().clear().apply();
    try{Transport.save(this,network);}catch(Exception e){toast("设备未能保存配对，请保持掌桌开启");}
    home();});
  }else if(token.isEmpty()){status.setText("等待配对");offline();if(network!=null)joinRoute(0);}
 }
 void offline(){
  content.removeAllViews();left.setVisibility(View.GONE);stage.setVisibility(View.VISIBLE);foot.removeAllViews();
  content.addView(label("连接你的 Mac",26,INK,true));
  if(network!=null)content.addView(button("连接已配对的 Mac",true,v->connections()));
  content.addView(label("用 USB 连接这台设备，在 Mac 桌面双击「掌桌原生」。",17,MUTED,false));
 }
 @Override protected void onResume(){super.onResume();running=true;handler.post(tick);monitor.resume();}
 @Override public void onRequestPermissionsResult(int code,String[] permissions,int[] results){
  super.onRequestPermissionsResult(code,permissions,results);if(code==77)monitor.resume();
 }
 @Override protected void onPause(){if(live!=null){live.stop();live.stamp="";String auth=token;worker.execute(()->{try{post(obj("cmd","leave"),auth);}catch(Exception ignored){}});}running=false;handler.removeCallbacks(tick);super.onPause();}
 @Override protected void onDestroy(){epoch++;monitor.destroy();closeLink();worker.shutdownNow();inputWorker.shutdownNow();super.onDestroy();}
 @Override public void onConfigurationChanged(Configuration c){super.onConfigurationChanged(c);if(live!=null){live.post(()->liveLayout());return;}navSignature="";bodySignature="";if(ui!=null)mobileLayout();else layoutPanes();if(latest!=null)last="";else if(apps!=null)gridApps("");}
 @Override public void onBackPressed(){backNative();}
 final Runnable tick=new Runnable(){public void run(){if(!running)return;sync();handler.postDelayed(this,850);}};
 static JSONObject obj(Object... pairs){
  JSONObject o=new JSONObject();try{for(int i=0;i<pairs.length;i+=2)o.put((String)pairs[i],pairs[i+1]);}catch(Exception e){throw new IllegalArgumentException(e);}return o;
 }
 interface Result{void accept(JSONObject d);}
 Peer peer;
 boolean fastInput;
 long peerCooldown;
 volatile Transport transport=new Transport();
 String linkLabel="USB";
 JSONObject network;
 void connections(){
  LinearLayout l=panel("连接方式 · "+linkLabel);
  if(network!=null){
   l.addView(listAction("自动连接 · 局域网优先",v->joinRoute(0)));
   l.addView(listAction("局域网连接",v->join(false)));
   if(network.has("remote"))l.addView(listAction("异地连接 · 优先 P2P",v->join(true)));
   l.addView(listAction("设置中继地址",v->{
    dismiss();
    EditText host=new EditText(this);host.setSingleLine();host.setHint("服务器地址或域名");
    host.setText(getSharedPreferences("route",0).getString("host",network.optString("remote")));
    new AlertDialog.Builder(this).setTitle("异地中继 · 18996").setView(host).setNegativeButton("取消",null)
     .setPositiveButton("连接",(d,k)->{
      getSharedPreferences("route",0).edit().putString("host",host.getText().toString().trim()).apply();
      join(true);
     }).show();
   }));
   if(network.has("remote"))l.addView(listAction("仅用 VPS 中继",v->joinRoute(3)));
   l.addView(listAction("忘记网络配对",v->{
    dismiss();retryLink=false;
    if(!token.isEmpty()){
     String auth=token;Transport route=transport;
     worker.execute(()->{try{post(route,obj("cmd","bye"),auth);}catch(Exception ignored){}});
    }
    monitor.attach(false);closeLink();network=null;try{Transport.save(this,null);}catch(Exception ignored){}
    getSharedPreferences("route",0).edit().clear().apply();
    ++epoch;blocking=waiting=false;token="";offline();
   }));
  }
  l.addView(label("USB 连接请在 Mac 启动掌桌原生。首次异地连接，插线运行掌桌异地。之后打开应用自动连接。",15,SECOND,false));
  showPanel(l);
 }
 boolean retryLink;
 long retryAt;
 int delay=2;
 void join(boolean remote){if(remote)peerCooldown=0;joinRoute(remote?2:1);}
 void joinRoute(int mode){
  if(network==null||blocking)return;
  dismiss();int ver=++epoch;blocking=waiting=true;
  JSONObject data=network;
  String relayHost=getSharedPreferences("route",0).getString("host",data.optString("remote"));
  status.setText(mode==2?"异地连接中":"连接中");
  worker.execute(()->{
   for(int i=mode>=2?2:1;i<=2;i++){
    if(i==2&&(mode==1||relayHost.isEmpty()))break;
    final boolean remote=i==2;
    try{
     String host=remote?relayHost:data.getString("host");
     Transport route=new Transport(host,data.getInt("port"),data.getString("pin"));
     JSONObject session=post(route,obj("cmd","resume","grant",data.getString("grant")),"");
     String credential=session.getString("token");
     Peer attempt=null;
     Transport chosen=route;
     if(remote&&mode!=3&&session.optBoolean("peer")&&SystemClock.elapsedRealtime()>=peerCooldown){
      handler.post(()->{if(epoch==ver)status.setText("尝试直连");});
      try{
       attempt=new Peer(this);
       chosen=attempt.connect(this,route,credential);
      }catch(Exception ex){if(attempt!=null)attempt.close();attempt=null;}
     }
     final Transport selectedRoute=chosen;
     final Peer selectedPeer=attempt;
     handler.post(()->{
      if(epoch!=ver||isDestroyed()){if(selectedPeer!=null)selectedPeer.close();return;}
      closeLink();peer=selectedPeer;fastInput=session.optBoolean("fastInput");
      transport=selectedRoute;linkLabel=peer!=null?"P2P 直连":remote?"异地中继":"局域网";profile=peer!=null?"direct":remote?"remote":"usb";
      retryLink=false;delay=2;
      token=credential;monitor.attach(session.optBoolean("monitor"));blocking=waiting=false;apps=null;if(!remote)icons.clear();home();
     });
     return;
    }catch(Exception ignored){}
   }
   handler.post(()->{
    if(epoch!=ver||isDestroyed())return;
    blocking=waiting=false;
    if(token.isEmpty()){
     retryLink=true;retryAt=SystemClock.elapsedRealtime()+delay*1000L;
     status.setText(delay+" 秒后重试");delay=Math.min(30,delay*2);
    }else{status.setText("切换失败");toast("请检查网络、中继或重新用 USB 配对");}
   });
  });
 }
 void closeLink(){
  stopInput();
  if(peer!=null){peer.close();peer=null;}
 }
 void recover(){
  if(peer!=null)peerCooldown=SystemClock.elapsedRealtime()+60000;
  closeLink();
  if(live!=null){live.stop();stage.removeView(live);live=null;right.setVisibility(View.VISIBLE);}
  inputs.clear();id="";token="";apps=null;latest=null;
  if(alert!=null)alert.dismiss();
  dismiss();offline();joinRoute(0);
 }
 HttpURLConnection connection(String auth)throws Exception{
  return connection(transport,auth);
 }
 HttpURLConnection connection(Transport route,String auth)throws Exception{
  HttpURLConnection h=route.open();
  h.setConnectTimeout(2200);h.setReadTimeout(12000);h.setInstanceFollowRedirects(false);
  h.setRequestMethod("POST");h.setDoOutput(true);
  h.setRequestProperty("Origin",Transport.USB);h.setRequestProperty("Content-Type","application/json");h.setRequestProperty("Authorization","Bearer "+auth);
  return h;
 }
 JSONObject post(JSONObject q,String auth)throws Exception{
  return post(transport,q,auth);
 }
 JSONObject post(Transport route,JSONObject q,String auth)throws Exception{
  HttpURLConnection h=connection(route,auth);
  try{
   if("resume".equals(q.optString("cmd"))||"probe".equals(q.optString("cmd")))h.setReadTimeout(6000);
   byte[] body=q.toString().getBytes("UTF-8");
   h.setFixedLengthStreamingMode(body.length);
   try(OutputStream out=h.getOutputStream()){out.write(body);}
   int rc=h.getResponseCode();
   if(rc==401)return obj("lost",true,"error","配对或连接已过期");
   try(InputStream in=rc>=400?h.getErrorStream():h.getInputStream()){
    ByteArrayOutputStream bytes=new ByteArrayOutputStream();byte[] buf=new byte[16384];int n;
    while((n=in.read(buf))!=-1)bytes.write(buf,0,n);
    return new JSONObject(bytes.toString("UTF-8"));
   }
  }finally{h.disconnect();}
 }
 void request(JSONObject q,Result cb){
  boolean poll=q.optString("cmd").equals("nativeSync")||q.optString("cmd").equals("live")&&!q.has("fit");
  if(poll&&waiting)return;
  if(!poll&&blocking)return;
  if(!poll)blocking=true;
  waiting=true;final int ver=epoch;String auth=token;
  worker.execute(()->{
   JSONObject r;
   try{r=post(q,auth);}catch(Exception e){r=obj("lost",true,"error","连接中断，请检查 Mac 服务");}
   final JSONObject d=r;
   handler.post(()->{
    if(q.has("press"))monitor.acting=false;
    if(ver!=epoch||isDestroyed())return;
    if(!poll)blocking=false;
    waiting=blocking;
    if(d.optBoolean("lost")&&network!=null&&!token.isEmpty()&&!blocking){recover();return;}
    if(d.optBoolean("closed")&&!id.isEmpty()){toast(name+" 已退出");home();return;}
    if(d.has("error")){
     if(q.optString("cmd").equals("live")&&live!=null){
      if(!q.has("fit")){live.stop();live.stamp="";}
      if(!status.getText().toString().equals("未同步")&&poll)toast(d.optString("error"));
     }
     status.setText("未同步");status.setTextColor(0xffa6442a);
     if(!poll)toast(d.optString("error"));last="";bodySignature="";navSignature="";
     if(token.isEmpty())offline();
     return;
    }
    if(live==null){status.setText("●");status.setTextColor(GREEN);}cb.accept(d);
   });
  });
 }
 WindowView live;
 String profile="usb";
 boolean virtual;
 int livePoll=0;
 int hdOrientation;
 void enableHD(){
  WindowView owner=live;
  if(owner==null||owner.getWidth()<240||owner.getHeight()<240||owner.stamp.isEmpty()||blocking)return;
  int w=owner.getWidth(),h=owner.getHeight();
  float divisor=Math.max(2f,Math.max(w,h)/1440f);
  hdOrientation=getResources().getConfiguration().orientation;
  owner.stop();owner.stamp="";
  liveStatus("正在切换高清屏…");
  refreshLive(obj("cmd","live","id",id,"fit",true,"layout","virtual","stamp",latest.optString("stamp"),
    "fitW",Math.round(w/divisor),"fitH",Math.round(h/divisor)));
 }
 final Runnable rotateHD=()->{
  if(!running||live==null||latest==null||!"virtual".equals(latest.optString("layout"))||
     hdOrientation==0||hdOrientation==getResources().getConfiguration().orientation)return;
  if(!blocking&&!waiting)enableHD();
 };
 void liveLayout(){
  if(live==null)return;
  live.layoutImage();
  handler.removeCallbacks(rotateHD);handler.postDelayed(rotateHD,80);
 }
 void liveStatus(String text){
  if(live==null)return;
  warmInput();
  if(live.ready&&inputLink!=null&&inputLink.rtt>0)text+=" · "+inputLink.rtt+"ms";
  status.setTextSize(wide()?12:10);status.setText(text);status.setTextColor(live.ready?GREEN:SECOND);
 }
 void refreshLive(JSONObject q){
  if(monitor.enabled)q.remove("alerts");
  if(live==null)return;
  WindowView owner=live;
  request(q,d->{
   if(live!=owner||!running)return;
   if(d.has("stamp")){
    latest=d;virtual=d.optBoolean("virtual");
    owner.update(d);if(owner.ready)liveStatus(owner.resolution);
    if("virtual".equals(d.optString("layout"))&&hdOrientation!=0
       &&hdOrientation!=getResources().getConfiguration().orientation&&!blocking){
     handler.removeCallbacks(rotateHD);handler.postDelayed(rotateHD,80);
    }
   }
   if(autoHD&&d.has("stamp")&&!isDesktop()&&!virtual){
    autoHD=false;
    owner.post(()->{if(running&&live==owner&&!virtual)enableHD();});
   }
   if(!monitor.enabled&&q.optBoolean("alerts"))popup(d.optJSONObject("popup"));
  });
 }
 final ExecutorService inputWorker=Executors.newSingleThreadExecutor();
 InputLink inputLink;
 void stopInput(){
  if(inputLink!=null)inputLink.close();
  inputLink=null;
 }
 void warmInput(){
  if(!fastInput||live==null||transport.factory==null||!live.ready||!running)return;
  if(inputLink==null||inputLink.view!=live||inputLink.revision!=live.revision||inputLink.closed){
   stopInput();inputLink=new InputLink(this,live);
  }
 }
 static class Input {
  final long created=SystemClock.elapsedRealtime();
  volatile long sent;
  final WindowView view;
  final int revision;
  final JSONObject data;
  final Result done;
  Input(WindowView v,JSONObject q,Result cb){view=v;revision=v.revision;data=q;done=cb;}
 }
 final ArrayDeque<Input> inputs=new ArrayDeque<>();
 boolean sending;
 void touch(JSONObject values){enqueue(values,null);}
 void enqueue(JSONObject values,Result cb){
  if(!running||live==null||!live.ready||blocking||inputs.size()>=16){
   if(cb!=null)cb.accept(obj("error","画面正在切换，请稍后重试"));
   return;
  }
  try{
   values.put("cmd","touch").put("id",id).put("stamp",live.stamp);
   Input prev=inputs.peekLast();
   if(prev!=null&&prev.view==live&&prev.revision==live.revision&&
      "scroll".equals(values.optString("kind"))&&"scroll".equals(prev.data.optString("kind"))&&
      values.optDouble("x")==prev.data.optDouble("x")&&values.optDouble("y")==prev.data.optDouble("y")){
    for(String k:new String[]{"dx","dy"})prev.data.put(k,prev.data.optInt(k)+values.optInt(k));
    return;
   }
  }catch(JSONException e){throw new IllegalArgumentException(e);}
  warmInput();
  if(inputLink!=null){
   if(!inputLink.offer(new Input(live,values,cb))&&cb!=null)cb.accept(obj("error","触控繁忙"));
   return;
  }
  inputs.add(new Input(live,values,cb));dispatchInput();
 }
 void dispatchInput(){
  if(sending||inputs.isEmpty())return;
  Input next=inputs.remove();
  if(!running||live!=next.view||live.revision!=next.revision){
   if(next.done!=null)next.done.accept(obj("error","画面已变化，请重新点选"));
   dispatchInput();return;
  }
  sending=true;String auth=token;Transport target=transport;
  inputWorker.execute(()->{
   JSONObject r;
   try{r=post(target,next.data,auth);}catch(Exception e){r=obj("error","未能确认操作，请检查 Mac 窗口");}
   final JSONObject result=r;
   handler.post(()->{
    sending=false;
    if(next.done!=null)next.done.accept(result);
    else if(running&&live==next.view&&result.has("error"))toast(result.optString("error"));
    dispatchInput();
   });
  });
 }
 boolean isDesktop(){return "@desktop".equals(id);}
 void desktop(){
  dismiss();
  new AlertDialog.Builder(this).setTitle("控制整个 Mac 主屏？")
   .setMessage("主屏上所有窗口、通知和私人内容都可能显示。触控会操作真实桌面。返回首页结束。")
   .setNegativeButton("取消",null).setPositiveButton("开始控制",(d,k)->request(obj("cmd","desktop"),r->{
    id="@desktop";name="Mac 主屏";latest=null;showWindow();
   })).show();
 }
 void remotePanel(){
  LinearLayout panel=panel("远程操作");
  String[][] keys={{"全选","selectAll","复制","copy","粘贴","paste","撤销","undo"},
   {"上翻页","pageUp","下翻页","pageDown","退格","delete","回车","enter"},
   {"←","left","↑","up","↓","down","→","arrowRight"},
   {"Esc","escape","Tab","tab","上滑","swipeUp","下滑","swipeDown"}};
  for(String[] group:keys){
   LinearLayout row=box(true);add(panel,row,-1,-2,0,8);
   for(int j=0;j<group.length;j+=2){
    String key=group[j+1];
    Button b=pill(group[j],TINT,BLUE,v->remoteKey(key));pad(b,1,4);b.setTextSize(14);
    add(row,b,0,dp(48),1,4);
   }
  }
  panel.addView(listAction("实时键盘",v->{dismiss();if(live!=null)live.text.keyboard();}));
  panel.addView(listAction("整段输入",v->{dismiss();inputText();}));
  panel.addView(label("复制将 Mac 选中文字放到本机。粘贴会将本机剪贴板文字写到 Mac，最多 32 KB。回车可能发送消息。",14,SECOND,false));
  showPanel(panel);
 }
 void remoteKey(String kind){remoteKey(kind,"");}
 void remoteKey(String kind,String focusKey){
  if(live==null||!live.ready){toast("请等待画面就绪");return;}
  android.content.ClipboardManager cm=(android.content.ClipboardManager)getSystemService(CLIPBOARD_SERVICE);
  JSONObject q=obj("kind",kind);
  if("paste".equals(kind)){
   ClipData clip=cm.getPrimaryClip();
   CharSequence text=clip==null||clip.getItemCount()==0?null:clip.getItemAt(0).getText();
   if(TextUtils.isEmpty(text)||text.length()>32768){toast("请先复制 32 KB 以内的文字");return;}
   q=obj("kind","paste","text",text.toString());
  }
  if(kind.startsWith("swipe")){
   q=live.point(live.getWidth()/2f,live.getHeight()/2f);
   try{q.put("kind","scroll").put("dy",("swipeUp".equals(kind)?-1:1)*Math.max(100,Math.round(live.getHeight()*.65f/live.scale)));}
   catch(JSONException e){return;}
  }
  if(!focusKey.isEmpty())Monitor.put(q,"focus",focusKey);
  enqueue(q,r->{
   if(r.has("error")){toast(r.optString("error"));return;}
   if("copy".equals(kind)&&r.has("clipboard")&&running){
    cm.setPrimaryClip(ClipData.newPlainText("掌桌",r.optString("clipboard")));
    toast("已复制到本机");
   }
  });
 }
 void inputText(){
  WindowView owner=live;
  EditText edit=new EditText(this);edit.setSingleLine();edit.setHint("先点 Mac 窗口内的输入框");
  edit.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_DONE);
  LinearLayout panel=box(false);pad(panel,16,8);panel.addView(edit);
  CheckBox direct=new CheckBox(this);direct.setText("直接写入（不使用 Mac 剪贴板）");panel.addView(direct);
  AlertDialog dialog=new AlertDialog.Builder(this).setTitle("输入到 Mac").setView(panel)
   .setNeutralButton("退格",null).setNegativeButton("取消",null).setPositiveButton("输入",null).create();
  dialog.setOnShowListener(d->{
   Button send=dialog.getButton(DialogInterface.BUTTON_POSITIVE),del=dialog.getButton(DialogInterface.BUTTON_NEUTRAL);
   View.OnClickListener write=v->{
    if(live!=owner||!send.isEnabled()||(v==send&&edit.length()==0))return;
    send.setEnabled(false);del.setEnabled(false);edit.setEnabled(false);
    enqueue(v==del?obj("kind","delete"):obj("kind",direct.isChecked()?"type":"paste","text",edit.getText().toString()),r->{
     if(!dialog.isShowing())return;
     if(!r.has("error")&&v==send){dialog.dismiss();return;}
     send.setEnabled(true);del.setEnabled(true);edit.setEnabled(true);edit.requestFocus();
     if(r.has("error"))edit.setError(r.optString("error"));
    });
   };
   send.setOnClickListener(write);del.setOnClickListener(write);
   edit.setOnEditorActionListener((v,action,event)->{
    if(action!=android.view.inputmethod.EditorInfo.IME_ACTION_DONE)return false;
    send.performClick();return true;
   });
   edit.requestFocus();
  });
  dialog.setOnDismissListener(d->edit.setText(""));
  dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE);
  dialog.show();
 }
 void releaseWindow(){
  if(live==null)return;
  WindowView old=live;live=null;old.stop();virtual=false;hdOrientation=0;
  stage.removeView(old);right.setVisibility(View.VISIBLE);foot.removeAllViews();
  status.setOnClickListener(null);String auth=token;
  worker.execute(()->{try{post(obj("cmd","leave"),auth);}catch(Exception ignored){}});
 }
 void mode(boolean picture){
  if(blocking)return;
  dismiss();String key=id,text=name;
  getSharedPreferences("mode",0).edit().putBoolean(key,picture).apply();
  home();open(key,text);
 }
 Button fitButton;
 void fitWindow(){
  WindowView owner=live;
  if(owner==null||owner.getHeight()==0||latest==null||!owner.ready)return;
  owner.viewSize(2);
  if("virtual".equals(latest.optString("layout"))){enableHD();return;}
  request(obj("cmd","live","id",id,"dimensions",true),limits->{
   if(owner!=live||!owner.stamp.equals(limits.optString("stamp")))return;
   if(!limits.optBoolean("writable")){toast("窗口尺寸固定，可用铺满后双指平移");return;}
   float ratio=owner.getWidth()/(float)owner.getHeight();
   int w=Math.round(Math.min(limits.optInt("maxW")-8,(limits.optInt("maxH")-8)*ratio));
   if(w<120||w/ratio<120){toast("当前屏幕空间不足");return;}
   refreshLive(obj("cmd","live","id",id,"fit",true,"layout","local","stamp",owner.stamp,"fitW",w,"fitH",Math.round(w/ratio)));
  });
 }
 boolean autoHD;
 void showWindow(){
  autoHD=!isDesktop()&&getSharedPreferences("mode",0).getBoolean("hd",false);
  header(name,false);status.setText("连接中");status.setOnClickListener(v->{if(live!=null){live.stop();live.retries=0;live.start();}});
  left.setVisibility(View.GONE);stage.setVisibility(View.VISIBLE);right.setVisibility(View.GONE);
  stage.setBackgroundColor(0xffe8edf3);live=new WindowView(this);add(stage,live,-1,0,1,0);
  foot.removeAllViews();foot.setBackgroundColor(WHITE);pad(foot,7,7);
  LinearLayout row=box(true);foot.addView(row,-1,-2);
  fitButton=pill("铺满",GRAY,DARK,v->{
   if(live==null)return;
   if(live.zoom>1.01f)live.viewSize(2);
   else{live.viewSize(3);if(live.zoom>1.01f)toast("双指平移查看边缘，点全览恢复");}
  });
  add(row,fitButton,0,dp(46),1,4);
  if(!isDesktop())add(row,pill("贴合",GRAY,DARK,v->fitWindow()),0,dp(46),1,4);
  if(!isDesktop())add(row,pill("分区",GRAY,DARK,v->{
   request(obj("cmd","live","id",id,"regions",true),d->{
    if(live==null||!live.stamp.equals(d.optString("stamp")))return;
    JSONArray areas=d.optJSONArray("regions");
    LinearLayout panel=panel("聚焦窗口区域");
    if(areas!=null&&areas.length()>0){
     for(int i=0;i<areas.length();i++){
      JSONObject area=areas.optJSONObject(i);
      int percent=(int)Math.round(area.optDouble("w")*100);
      String part=area.optDouble("x")<.08&&percent<45?"左栏":area.optDouble("x")>.55?"右栏":percent>=45?"主区域":"中栏";
      panel.addView(listAction(part+"  ·  窗口宽度 "+percent+"%",x->{dismiss();if(live!=null&&live.stamp.equals(d.optString("stamp")))live.region(area);}));
     }
     rule(panel);
    }
    String[] names={"放大左侧","放大中间","放大右侧","还原全览"};
    for(int i=0;i<names.length;i++){float f=i==3?-1:i*.5f;panel.addView(listAction(names[i],x->{dismiss();if(live!=null)live.focus(f);}));}
    showPanel(panel);
   });
  }),0,dp(46),1,4);
  if(!isDesktop())add(row,pill("尺寸",GRAY,DARK,v->sizePanel()),0,dp(46),1,4);
  Button keyboard=pill("键盘",GRAY,DARK,v->live.text.keyboard());
  keyboard.setOnLongClickListener(v->{inputText();return true;});
  add(row,keyboard,0,dp(46),1,4);
  add(row,pill("操作",TINT,BLUE,v->remotePanel()),0,dp(46),1,0);
  for(int i=0;i<row.getChildCount();i++){pad(row.getChildAt(i),1,5);if(!wide())((Button)row.getChildAt(i)).setTextSize(13);}
  refreshLive(obj("cmd","live","id",id,"alerts",true));
 }
 void sizePanel(){
  WindowView owner=live;
  if(owner==null||latest==null||owner.stamp.isEmpty())return;
  request(obj("cmd","live","id",id,"dimensions",true),limits->{
   if(live!=owner||!owner.stamp.equals(limits.optString("stamp")))return;
   LinearLayout l=panel("窗口尺寸");
   boolean experiment="virtual".equals(latest.optString("layout"));
   boolean adjustable=limits.optBoolean("writable")&&!experiment;
   int maxW=Math.max(160,limits.optInt("maxW")-24),maxH=Math.max(160,limits.optInt("maxH")-24);
   int window=latest.optInt("window");
   TextView actual=txt("Mac 窗口  "+owner.width+" × "+owner.height+" 点",16,DARK,true);pad(actual,10,12);l.addView(actual);
   if(adjustable){
    SeekBar width=new SeekBar(this),height=new SeekBar(this);
    width.setMax(maxW);height.setMax(maxH);width.setMin(120);height.setMin(120);
    width.setProgress(owner.width);height.setProgress(owner.height);
    TextView wt=txt("",15,DARK,false),ht=txt("",15,DARK,false);
    Switch lock=new Switch(this);lock.setText("锁定当前宽高比");lock.setTextColor(DARK);pad(lock,10,10);
    LinearLayout presets=box(true);add(l,presets,-1,-2,0,12);
    pad(wt,12,4);pad(ht,12,4);l.addView(wt);l.addView(width,-1,dp(44));l.addView(ht);l.addView(height,-1,dp(44));l.addView(lock);
    Button apply=pill("调整 Mac 窗口",BLUE,WHITE,null);
    class Dimensions implements SeekBar.OnSeekBarChangeListener {
     float ratio;
     void render(){
      wt.setText("宽度   "+width.getProgress()+" 点");ht.setText("高度   "+height.getProgress()+" 点");
      apply.setText("应用  "+width.getProgress()+" × "+height.getProgress());
     }
     void preset(float ratio){
      lock.setChecked(false);
      int w=Math.round(Math.min(maxW,maxH*ratio));
      width.setProgress(w);height.setProgress(Math.round(w/ratio));render();
     }
     public void onProgressChanged(SeekBar b,int v,boolean user){
      if(user&&lock.isChecked()){
       if(b==width){
        height.setProgress(Math.round(v/ratio));width.setProgress(Math.round(height.getProgress()*ratio));
       }else{
        width.setProgress(Math.round(v*ratio));height.setProgress(Math.round(width.getProgress()/ratio));
       }
      }
      render();
     }
     public void onStartTrackingTouch(SeekBar b){}
     public void onStopTrackingTouch(SeekBar b){}
    }
    Dimensions size=new Dimensions();width.setOnSeekBarChangeListener(size);height.setOnSeekBarChangeListener(size);
    lock.setOnCheckedChangeListener((b,v)->size.ratio=width.getProgress()/(float)height.getProgress());
    size.render();
    String[] labels={"随屏","9∶16","1∶1","16∶9","最大"};
    float[] ratios={owner.getWidth()/(float)Math.max(1,owner.getHeight()),9f/16,1,16f/9,maxW/(float)maxH};
    for(int i=0;i<labels.length;i++){
     float ratio=ratios[i];Button b=pill(labels[i],TINT,BLUE,v->size.preset(ratio));pad(b,1,3);b.setTextSize(13);
     add(presets,b,0,dp(42),1,3);
    }
    apply.setOnClickListener(v->{
     if(live!=owner||latest==null||latest.optInt("window")!=window){dismiss();toast("窗口已变化");return;}
     int w=width.getProgress(),h=height.getProgress();
     dismiss();
     request(obj("cmd","live","id",id,"fit",true,"layout","local","stamp",owner.stamp,"fitW",w,"fitH",h),d->{
      if(live!=owner||!d.has("stamp"))return;
      latest=d;virtual=d.optBoolean("virtual");owner.update(d);
      boolean limited=Math.abs(w-owner.width)>2||Math.abs(h-owner.height)>2;
      toast((limited?"受应用或屏幕限制，实际为 ":"已调整至 ")+owner.width+" × "+owner.height);
     });
    });
    add(l,apply,-1,dp(48),0,8);
   }else{
    TextView t=txt(experiment?"请先还原独立屏，再调整窗口尺寸。":"Mac 未开放此窗口的尺寸调整。小窗口可用控件模式阅读，或选择原像素显示。",15,SECOND,false);
    pad(t,10,10);l.addView(t);
   }
   if(virtual)l.addView(listAction("恢复最初的窗口尺寸",v->{dismiss();refreshLive(obj("cmd","live","id",id,"fit",false));}));
   rule(l);
   TextView hint=txt("仅调整本机显示  ·  视频 "+owner.resolution,14,SECOND,false);pad(hint,10,12);l.addView(hint);
   LinearLayout row=box(true);l.addView(row,-1,-2);
   String[] choices={"原像素","适中","全览","铺满"};
   for(int i=0;i<choices.length;i++){
    int index=i;
    Button b=pill(choices[i],GRAY,DARK,v->{dismiss();owner.viewSize(index);});pad(b,2,5);
    add(row,b,0,dp(44),1,4);
   }
   showPanel(l);
  });
 }
 void liveOptions(){
  LinearLayout l=panel(name+" · 实时窗口");
  l.addView(listAction("剪贴板和远程按键",v->{dismiss();remotePanel();}));
  if(!isDesktop())l.addView(listAction("切换到原生控件",v->mode(false)));
  if(!isDesktop()&&latest!=null){
   l.addView(listAction("自定窗口尺寸和比例",v->{dismiss();sizePanel();}));
   if(!virtual)l.addView(listAction("按设备宽度调整 Mac 窗口",v->{
    dismiss();refreshLive(obj("cmd","live","id",id,"fit",true,"layout","local","stamp",live.stamp,
     "fitW",getResources().getConfiguration().screenWidthDp,"fitH",getResources().getConfiguration().screenHeightDp-130));
   }));
   l.addView(listAction(virtual?"还原 Mac 窗口":"独立高清屏",v->{
    dismiss();
    if(virtual){refreshLive(obj("cmd","live","id",id,"fit",false));return;}
    new AlertDialog.Builder(this).setTitle("移动这个窗口到临时屏幕？")
     .setMessage("按设备方向创建 2× 副屏。无实体显示器时会临时替换同尺寸主屏，桌面可能闪动，窗口排列可能改变。退出时尝试还原。")
     .setNegativeButton("取消",null).setPositiveButton("开启",(di,k)->{
      enableHD();
     }).show();
   }));
   if(latest.optInt("count")>1)l.addView(listAction("下一个窗口",v->{dismiss();request(obj("cmd","cycle","id",id),d->sync());}));
   l.addView(listAction("Mac 菜单栏",v->commands(new ArrayList<>(),new ArrayList<>())));
   l.addView(listAction("识别窗口文字",v->recognizeWindow()));
  }
  String quality="direct".equals(profile)||"remote".equals(profile)?"自适应":"usb".equals(profile)?"高清":"lan".equals(profile)?"均衡":"省流";
  l.addView(listAction("传输画质 · "+quality+" · "+linkLabel,v->{
   dismiss();new AlertDialog.Builder(this).setTitle("传输画质 · "+linkLabel)
    .setItems(new String[]{"自适应 · 高清文字","高清  ·  45 帧上限","均衡  ·  30 帧上限","省流  ·  24 帧上限"},(d,i)->{
     profile=new String[]{peer==null?"remote":"direct","usb","lan","wan"}[i];if(live!=null){live.stop();live.start();}
    }).show();
  }));
  l.addView(listAction(live.drag?"恢复滑动浏览":"启用拖拽",v->{live.drag=!live.drag;dismiss();}));
  l.addView(listAction(live.reverseClick?"恢复单击":"轻触时双击",v->{live.reverseClick=!live.reverseClick;dismiss();}));
  l.addView(listAction("关闭窗口画面并返回首页",v->home()));
  if(!isDesktop()&&latest!=null){
   Button quit=listAction("退出 "+name,v->{dismiss();finishRemote();});quit.setTextColor(0xffad252a);l.addView(quit);
  }
  TextView note=txt("轻点输入框打字，长按拖选后复制，长按输入框粘贴。长按菜单也可点右键。贴合会临时调整 Mac 窗口，铺满后可双指平移。",14,SECOND,false);pad(note,12,10);l.addView(note);
  showPanel(l);
 }

 void sync(){
  if(retryLink&&!waiting&&running&&network!=null&&SystemClock.elapsedRealtime()>=retryAt)joinRoute(0);
  if(token.isEmpty()||waiting||!running)return;
  if(live!=null){refreshLive(obj("cmd","live","id",id,"alerts",!isDesktop()&&++livePoll%2==0,
    "videoStamp",live.stamp,"videoDelay",live.feedback()));return;}
  request(obj("cmd","nativeSync","id",id,"known",last,"observer",monitor.enabled),d->{
   if(!monitor.enabled)popup(d.optJSONObject("popup"));
   if(d.has("rows")&&!id.isEmpty()&&!blocking)render(d);
  });
 }
 void popup(JSONObject eventData){
  JSONObject raw=eventData;
  if(!running)return;
  // A borderless Mac window can be reported as a dialog with no content.
  if(live!=null&&raw!=null&&raw.optString("title").trim().isEmpty()
     &&raw.optJSONArray("lines")!=null&&raw.optJSONArray("lines").length()==0
     &&raw.optJSONArray("buttons")!=null&&raw.optJSONArray("buttons").length()==0)raw=null;
  final JSONObject p=raw;
  if(p==null||!p.has("source")){
   if(alert!=null)alert.dismiss();alert=null;skip="";dialogID="";return;
  }
  String signature=p.toString();
  if(signature.equals(skip)||signature.equals(dialogID))return;
  if(alert!=null)alert.dismiss();
  dialogID=signature;
  LinearLayout l=box(false);pad(l,22,14);
  JSONArray lines=p.optJSONArray("lines"),buttons=p.optJSONArray("buttons");
  for(int i=0;i<lines.length();i++)add(l,label(lines.optString(i),17,INK,false),-1,-2,0,10);
  for(int i=0;i<buttons.length();i++){
   JSONObject b=buttons.optJSONObject(i);
   add(l,button(b.optString("title"),true,v->{
    if(p.has("event"))monitor.press(b.optString("key"));
    else request(obj("cmd","alerts","alert",b.optString("key")),this::popup);
   }),-1,-2,0,8);
  }
  if(p.has("event")&&!p.optBoolean("system"))l.addView(listAction("前往 "+p.optString("source")+"   ›",v->{alert.dismiss();monitor.jump(p);}));
  ScrollView wrap=new ScrollView(this);wrap.addView(l);
  alert=new AlertDialog.Builder(this).setTitle(p.optString("source")+(p.optString("title").isEmpty()?"":"  ·  "+p.optString("title"))).setView(wrap).setNegativeButton("稍后处理",null).create();
  alert.setOnDismissListener(x->{
   if(p.has("event")&&p.optString("event").equals(monitor.shown)){monitor.deferred.add(monitor.shown);monitor.shown="";}
   if(signature.equals(dialogID)){skip=signature;dialogID="";}});
  alert.show();
 }
 void home(){
  if(token.isEmpty()){offline();return;}
  if(blocking)return;
  releaseWindow();
  if(browserBar!=null){stage.removeView(browserBar);browserBar=null;}
  rememberDraft();editorScope="";history.clear();currentPage="";pendingPage="";navSignature="";traySignature="";compactNav=false;
  dismiss();handleMenu(null);ui=null;if(tabs!=null)stage.removeView(tabs);tabs=null;
  id="";name="";dirty=false;last="";latest=null;fieldKey="";showLeft=false;
  title.setText("掌桌");tab.setVisibility(View.GONE);foot.removeAllViews();editor=null;
  left.setVisibility(View.GONE);stage.setVisibility(View.VISIBLE);content.removeAllViews();
  if(apps!=null){drawApps();return;}
  add(content,label("正在读取 Mac 应用…",17,SECOND,false),-1,-2,0,14);
  JSONObject catalog=obj("cmd","apps");
  if("异地中继".equals(linkLabel)||peer!=null){
   JSONArray cached=new JSONArray();
   for(String key:icons.keySet())if(icons.get(key)!=null&&cached.length()<500)cached.put(key);
   catalog=obj("cmd","apps","compactIcons",true,"cachedIcons",cached);
  }
  request(catalog,d->{apps=d.optJSONArray("apps");drawApps();});
 }
 static final int BLUE=0xff245de4,GRAY=0xfff2f4f8,TINT=0xffe7efff,DARK=0xff172333,SECOND=0xff627084;
 final Map<String,Bitmap> icons=new HashMap<>();
 final ArrayDeque<String> history=new ArrayDeque<>();
 final Map<String,String> drafts=new HashMap<>();
 JSONObject ui;
 boolean compactNav=false;
 String menuSig="",currentPage="",editorScope="",editorValue="",pendingPage="";
 AlertDialog sheet,macMenu;
 EditText filter;
 HorizontalScrollView tabs;
 LinearLayout appList;
 TextView composeState;
 Button sendBtn;
 int accent(){return BLUE;}
 int padX(){return getResources().getConfiguration().screenWidthDp>940?26:15;}
 void round(View v,int color,int radius,int stroke){
  GradientDrawable bg=new GradientDrawable();bg.setColor(color);bg.setCornerRadius(dp(radius));
  if(stroke!=0)bg.setStroke(Math.max(1,dp(1)),stroke);
  if(v.isClickable())v.setBackground(new RippleDrawable(android.content.res.ColorStateList.valueOf(0x1e4c6ac0),bg,null));else v.setBackground(bg);
 }
 TextView txt(String str,int sz,int color,boolean bold){TextView v=label(str,sz,color,bold);v.setIncludeFontPadding(false);return v;}
 void cut(TextView v,int lines){v.setMaxLines(lines);v.setEllipsize(TextUtils.TruncateAt.END);}
 Button pill(String text,int bg,int fg,View.OnClickListener f){
  Button b=button(text,false,f);round(b,bg,12,0);b.setTextColor(fg);b.setTextSize(14);b.setTypeface(Typeface.DEFAULT_BOLD);pad(b,12,8);b.setMinimumHeight(dp(42));b.setMinHeight(dp(42));b.setSingleLine();b.setEllipsize(TextUtils.TruncateAt.END);return b;
 }
 ImageView icon(String key,int size){
  ImageView im=new ImageView(this);im.setImageBitmap(icons.get(key));im.setScaleType(ImageView.ScaleType.FIT_CENTER);
  im.setLayoutParams(new LinearLayout.LayoutParams(dp(size),dp(size)));return im;
 }
 void rule(LinearLayout l){View v=new View(this);v.setBackgroundColor(0xffe7eaf0);add(l,v,-1,Math.max(1,dp(1)),0,0);}
 View spacer(int h){View v=new View(this);v.setMinimumHeight(dp(h));return v;}
 void header(String text,boolean menu){
  bar.removeAllViews();bar.setBackgroundColor(WHITE);pad(bar,9,7);
  if(!id.isEmpty()){
   Button back=pill("‹",0,DARK,v->home());back.setTextSize(27);back.setContentDescription("全部应用");add(bar,back,dp(44),dp(46),0,0);
   if(menu){
    Button side=pill("☰",0,DARK,v->{if(wide())compactNav=!compactNav;else showLeft=!showLeft;mobileLayout();});
    side.setContentDescription("切换导航");side.setTextSize(18);add(bar,side,dp(44),dp(46),0,3);
   }
   add(bar,icon(id,33),dp(33),dp(33),0,7);
  }
  title=txt(text,id.isEmpty()?23:17,DARK,true);
  if(id.isEmpty())title.setTypeface(Typeface.SERIF,Typeface.BOLD_ITALIC);
  else {title.setOnClickListener(v->switchRunning());title.setContentDescription("切换运行窗口");}cut(title,1);add(bar,title,0,-2,1,8);
  status=txt("●",13,GREEN,true);status.setContentDescription("已连接");add(bar,status,-2,-2,0,9);
  dashboard.header();
  Button more=pill("⋯",GRAY,DARK,v->options());more.setTextSize(22);pad(more,0,0);more.setContentDescription("更多操作");add(bar,more,dp(48),dp(40),0,2);
 }
 void switchRunning(){
  if(apps==null||blocking)return;
  LinearLayout panel=panel("正在运行");
  for(int i=0;i<apps.length();i++){
   JSONObject a=apps.optJSONObject(i);
   if(!a.optBoolean("running")&&!id.equals(a.optString("id")))continue;
   panel.addView(listAction((id.equals(a.optString("id"))?"●   ":"")+a.optString("name"),v->{
    dismiss();if(id.equals(a.optString("id")))return;
    home();open(a.optString("id"),a.optString("name"));
   }));
  }
  showPanel(panel);
 }
 void options(){
  if(live!=null){liveOptions();return;}
  LinearLayout l=panel("更多操作");
  l.addView(listAction("关注与回执",v->dashboard.center()));
  if(id.isEmpty()){
   boolean hd=getSharedPreferences("mode",0).getBoolean("hd",false);
   l.addView(listAction(hd?"默认高清屏 · 已开启":"默认高清屏 · 未开启",v->{
    dismiss();getSharedPreferences("mode",0).edit().putBoolean("hd",!hd).apply();
    toast(hd?"已切换为原窗口":"下次打开应用将自动移到高清副屏，桌面可能闪动");
   }));
   l.addView(listAction("连接方式 · "+linkLabel,v->{dismiss();connections();}));
   l.addView(listAction("控制整个 Mac 主屏",v->desktop()));
  }
  if(!id.isEmpty())l.addView(listAction("切换到实时窗口",v->mode(true)));toolOptions(l);
  if(ui!=null){
   appendControls(l,ui.optJSONArray("tools"));
   JSONArray jumps=ui.optJSONArray("jumps");
   if(jumps!=null&&jumps.length()>0)l.addView(listAction("跳转到对话轮次",v->choose("对话轮次",jumps)));
  }
  l.addView(listAction("重新同步",v->{dismiss();last="";skip="";if(id.isEmpty()){apps=null;home();}else sync();}));
  if(!id.isEmpty())l.addView(listAction("返回全部应用",v->{dismiss();home();}));
  showPanel(l);
 }
 Button listAction(String s,View.OnClickListener f){Button b=pill(s,WHITE,DARK,f);b.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);b.setSingleLine(false);b.setMaxLines(3);pad(b,16,14);return b;}
 LinearLayout panel(String s){
  LinearLayout l=box(false);paint(l,WHITE,26);pad(l,16,18);TextView h=txt(s,22,DARK,true);pad(h,14,12);l.addView(h);rule(l);return l;
 }
 AlertDialog display(LinearLayout l){
  ScrollView sw=new ScrollView(this);sw.addView(l);
  AlertDialog dlg=new AlertDialog.Builder(this).setView(sw).create();
  dlg.show();Window window=dlg.getWindow();window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
  window.setGravity(Gravity.BOTTOM);window.setLayout(Math.min(getResources().getDisplayMetrics().widthPixels,dp(560)),-2);
  return dlg;
 }
 void dismiss(){if(sheet!=null)sheet.dismiss();sheet=null;}
 void showPanel(LinearLayout l){dismiss();sheet=display(l);}
 void choose(String title,JSONArray a){LinearLayout l=panel(title);appendControls(l,a);showPanel(l);}
 void appendControls(LinearLayout l,JSONArray a){
  if(a==null)return;
  for(int i=0;i<a.length();i++){
   JSONObject r=a.optJSONObject(i);String n=r.optString("text");
   if(n.isEmpty())continue;
   Button b=listAction((r.optBoolean("selected")?"✓  ":"")+n,v->{dismiss();perform(r);});
   b.setEnabled(!r.optString("op").isEmpty());l.addView(b,-1,-2);
  }
 }
 void handleMenu(JSONArray items){
  String key=items==null||items.length()==0?"":items.toString();
  if(menuSig.equals(key))return;
  menuSig=key;
  if(macMenu!=null){macMenu.setOnDismissListener(null);macMenu.dismiss();macMenu=null;}
  if(key.isEmpty()||!running)return;
  LinearLayout l=panel("选择");
  for(int i=0;i<items.length();i++){
   JSONObject r=items.optJSONObject(i);
   Button b=listAction((r.optBoolean("selected")?"✓  ":"")+r.optString("text"),v->perform(r));b.setEnabled(!r.optString("op").isEmpty());l.addView(b,-1,-2);
  }
  l.addView(listAction("取消",v->macMenu.dismiss()));
  macMenu=display(l);macMenu.setOnDismissListener(x->{if(menuSig.equals(key)){menuSig="";request(obj("cmd","action","id",id,"escape",true),this::render);}});
 }
 void perform(JSONObject r){
  if(r==null||blocking)return;
  String n=r.optString("text");
  if(r.optString("op").isEmpty()){toast("此控件当前不可用");return;}
  if(r.optString("op").matches("edit|range")){LinearLayout form=panel("编辑");form.addView(make(r,false));showPanel(form);return;}
  if(n.matches(".*(发送|Send|退出|删除|清空|批准|允许|归档|运行|支付|Delete|Approve|移除|重置|回退|完全权限).*")&&!r.optBoolean("session")){
   new AlertDialog.Builder(this).setTitle("在 Mac 上执行？").setMessage(n).setPositiveButton("确认",(d,x)->act(r)).setNegativeButton("取消",null).show();
  }else act(r);
 }
 void rememberDraft(){
  if(editor!=null&&dirty&&!editorScope.isEmpty())drafts.put(editorScope,editor.getText().toString());
 }
 void backNative(){
  if(showLeft){showLeft=false;mobileLayout();return;}
  if(id.isEmpty()){moveTaskToBack(true);return;}
  if(ui!=null&&!history.isEmpty()){
   String where=history.pop();JSONArray navs=ui.optJSONArray("nav");
   for(int i=0;i<navs.length();i++){
    JSONObject r=navs.optJSONObject(i);
    if(where.equals(r.optString("text"))&&!r.optString("op").isEmpty()){pendingPage=where;act(r);return;}
   }
  }
  home();
 }
 void drawApps(){
  ui=null;header("PalmDesk   ·   "+linkLabel,false);bar.setBackgroundColor(Dashboard.PAPER);
  nav.removeAllViews();stage.setBackgroundColor(Dashboard.PAPER);pad(content,18,10);content.removeAllViews();dashboard.summary();
  for(int i=0;i<apps.length();i++){
   JSONObject a=apps.optJSONObject(i);String k=a.optString("id");
   if(icons.get(k)==null){byte[] data=android.util.Base64.decode(a.optString("icon"),0);icons.put(k,BitmapFactory.decodeByteArray(data,0,data.length));}
  }
  EditText e=new EditText(this);filter=e;e.setHint("搜索应用");e.setTextColor(DARK);e.setTextSize(16);e.setSingleLine();round(e,WHITE,16,0);pad(e,18,10);add(content,e,-1,dp(50),0,12);
  appList=box(false);content.addView(appList,-1,-2);
  e.addTextChangedListener(new TextWatcher(){public void beforeTextChanged(CharSequence s,int a,int b,int c){}public void onTextChanged(CharSequence s,int a,int b,int c){gridApps(s.toString().trim().toLowerCase());}public void afterTextChanged(Editable e){}});
  gridApps("");right.scrollTo(0,0);content.setFocusableInTouchMode(true);content.requestFocus();
 }
 void gridApps(String query){
  appList.removeAllViews();if(query.isEmpty())dashboard.running();int n=Math.max(3,Math.min(9,(getResources().getConfiguration().screenWidthDp-30)/104));
  for(int set=0;set<2;set++){n=set==0?(getResources().getConfiguration().screenWidthDp>=650?6:3):Math.max(3,Math.min(9,(getResources().getConfiguration().screenWidthDp-30)/104));
   if(!query.isEmpty()&&set==0)continue;
   TextView heading=txt(set==0?"常用应用":query.isEmpty()?"全部应用":"搜索结果",16,DARK,true);pad(heading,6,12);appList.addView(heading);
   LinearLayout row=null;int j=0;
   for(int i=0;i<(set==0?IDS.length:apps.length());i++){
    String key=set==0?IDS[i]:apps.optJSONObject(i).optString("id");
    String s=set==0?NAMES[i]:apps.optJSONObject(i).optString("name");
    if(!icons.containsKey(key)||(!query.isEmpty()&&!s.toLowerCase().contains(query)&&!key.contains(query)))continue;
    if(j%n==0){row=box(true);add(appList,row,-1,-2,0,8);}
    LinearLayout item=box(false);item.setGravity(Gravity.CENTER);item.setOnClickListener(v->{hideKeyboard();open(key,s);});item.setContentDescription(s);item.setOnLongClickListener(v->appMenu(key,s));
    round(item,set==0?WHITE:0,17,0);item.addView(icon(key,60));TextView title=txt(s,13,DARK,set==0);cut(title,1);title.setGravity(Gravity.CENTER);pad(title,4,5);
    item.addView(title,-1,-2);add(row,item,0,dp(106),1,4);j++;
   }
   while(j%n!=0){add(row,new View(this),0,1,1,4);j++;}
  }
 }
 void hideKeyboard(){((android.view.inputmethod.InputMethodManager)getSystemService(INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(base.getWindowToken(),0);}
 void mobileLayout(){
  if(ui==null){layoutPanes();return;}
  boolean visible=nav.getChildCount()>0&&(wide()?!compactNav:showLeft);
  left.setVisibility(visible?View.VISIBLE:View.GONE);left.getLayoutParams().width=wide()?dp(getResources().getConfiguration().screenWidthDp<800?218:264):-1;
  stage.setVisibility(visible&&!wide()?View.GONE:View.VISIBLE);left.requestLayout();
 }
 String symbol(String s){
  switch(s){
   case "概览":return "▦";case "供应商":return "⇄";case "会话管理":return "◷";case "技能和MCP":return "⊞";case "指令提示词":return "✧";case "TOML":return "‹›";case "设置":return "⚙";case "关于":return "ⓘ";case "插件":return "⊞";case "自动化任务":return "◴";case "新建会话":case "新聊天":return "＋";
   case "复制":case "复制消息":return "⧉";case "编辑消息":return "✎";case "更多操作":return "•••";case "好的回答":return "赞";case "有问题的回答":return "踩";case "在新对话中分支":return "⑂";default:return "";
  }
 }
 void navigation(JSONObject model){
  JSONArray rows=model.optJSONArray("nav");
  nav.removeAllViews();if(rows.length()==0)return;
  boolean manager=!model.optString("mode").equals("chat");left.setBackgroundColor(manager?WHITE:0xfff5f6f8);pad(nav,11,12);
  LinearLayout brand=box(true);pad(brand,5,9);
  add(brand,icon(id,38),dp(38),dp(38),0,7);
  LinearLayout brandName=box(false);brandName.addView(txt(name,16,DARK,true));

  add(brand,brandName,0,-2,1,0);add(nav,brand,-1,-2,0,11);
  if(!manager){
   EditText search=new EditText(this);search.setHint("筛选会话");search.setTextSize(14);search.setSingleLine();round(search,WHITE,11,0);pad(search,12,6);add(nav,search,-1,dp(42),0,9);
   search.addTextChangedListener(new TextWatcher(){public void beforeTextChanged(CharSequence a,int b,int c,int d){} public void onTextChanged(CharSequence a,int b,int c,int d){
     for(int i=0;i<nav.getChildCount();i++){View v=nav.getChildAt(i);if(v.getTag() instanceof String)v.setVisibility(v.getTag().toString().toLowerCase().contains(a.toString().toLowerCase())?View.VISIBLE:View.GONE);}
   }public void afterTextChanged(Editable e){}});
  }
  for(int i=0;i<rows.length();i++){
   JSONObject r=rows.optJSONObject(i);String n=r.optString("text");
   if(r.optString("op").matches("edit|range")||r.optString("role").matches("AXCheckBox|AXRadioButton|AXSwitch")){add(nav,make(r,true),-1,-2,0,5);continue;}
   if(r.optString("op").isEmpty()){
    TextView t=txt(n,13,SECOND,false);pad(t,11,6);nav.addView(t);continue;
   }
   boolean active=r.optBoolean("selected")||n.equals(currentPage);
   boolean newChat=n.matches("新建会话|新聊天");
   LinearLayout line=box(true);line.setGravity(Gravity.CENTER_VERTICAL);
   line.setOnClickListener(v->{hideKeyboard();perform(r);});
   round(line,active?(manager?TINT:0xffe3e8ef):newChat?WHITE:0,11,newChat?0xffe2e5e9:0);pad(line,10,9);
   if(!symbol(n).isEmpty()){TextView ic=txt(symbol(n),19,active?BLUE:SECOND,false);add(line,ic,dp(26),-2,0,3);}
   LinearLayout stack=box(false);
   TextView t=txt(n,14,active&&manager?BLUE:DARK,active||newChat);cut(t,1);stack.addView(t);
   String meta=r.optString("meta");if(!meta.isEmpty()){TextView sub=txt(meta,11,SECOND,false);cut(sub,1);stack.addView(sub);}
   add(line,stack,0,-2,1,0);
   JSONArray context=r.optJSONArray("context");
   if(context!=null){line.setOnLongClickListener(v->{choose(n,context);return true;});Button dots=pill("⋯",0,SECOND,v->choose(n,context));pad(dots,0,0);add(line,dots,dp(30),dp(32),0,0);}
   if(r.optBoolean("session"))line.setTag(n);
   line.setMinimumHeight(dp(45));add(nav,line,-1,-2,0,3);
  }
 }
 String navSignature="",traySignature="",bodySignature="";
 LinearLayout toolrow;

 boolean syncing=false;
 void mobileComposer(JSONObject m){
  JSONObject r=m.optJSONObject("field");JSONArray tray=m.optJSONArray("tray");
  if(r==null){rememberDraft();foot.removeAllViews();editor=null;field=null;dirty=false;fieldKey="";return;}
  String k=r.optString("key"),raw=r.optString("value"),value=raw.trim().isEmpty()?"":raw;
  String scope=id+"#"+m.optString("title")+"#"+m.optString("conversation","");
  if(editor==null||!scope.equals(editorScope)){
   if(browserBar!=null){stage.removeView(browserBar);browserBar=null;}
  rememberDraft();editorScope=scope;
   String stored=drafts.get(scope);
   field=r;fieldKey=k;before=raw;dirty=stored!=null&&!stored.equals(value);
   foot.removeAllViews();pad(foot,padX(),10);foot.setBackgroundColor(WHITE);
   LinearLayout frame=box(false);round(frame,WHITE,20,0xffd4dae3);pad(frame,11,8);foot.addView(frame,-1,-2);
   editor=new EditText(this);editor.setTextColor(DARK);editor.setHintTextColor(SECOND);editor.setHint(r.optString("label"));editor.setTextSize(16);editor.setBackground(null);editor.setMaxLines(5);editor.setMinLines(1);editor.setMinHeight(dp(48));pad(editor,7,7);
   editor.setText(dirty?stored:value);editor.setSelection(editor.length());editor.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_DONE);
   editor.setSingleLine(true);editor.setHorizontallyScrolling(false);editor.setMaxLines(5);
   frame.addView(editor,-1,-2);
   toolrow=box(true);frame.addView(toolrow,-1,-2);
   composeState=txt("",12,SECOND,false);pad(composeState,8,3);foot.addView(composeState);composeState.setVisibility(View.GONE);
   editor.addTextChangedListener(new TextWatcher(){
    public void beforeTextChanged(CharSequence a,int b,int c,int d){}
    public void onTextChanged(CharSequence a,int b,int c,int d){}
    public void afterTextChanged(Editable e){
     if(syncing)return;
     dirty=!e.toString().equals(before.trim().isEmpty()?"":before);
     if(dirty)drafts.put(editorScope,e.toString());else drafts.remove(editorScope);
     updateSend();
    }
   });
   traySignature="";
  }else if(!dirty){
   before=raw;fieldKey=k;field=r;
   if(!value.equals(editor.getText().toString())){
    syncing=true;editor.setText(value);editor.setSelection(editor.length());syncing=false;
   }
  }
  String signature=tray.toString()+m.optString("send");
  if(!traySignature.equals(signature)){
   traySignature=signature;toolrow.removeAllViews();
   JSONArray others=new JSONArray();JSONObject model=null,plus=null,mic=null;
   for(int i=0;i<tray.length();i++){
    JSONObject t=tray.optJSONObject(i);String n=t.optString("text");
    if(n.startsWith("添加文件"))plus=t;
    else if(n.startsWith("选择模型")||n.startsWith("GPT-")||n.startsWith("Claude")||n.contains("推理等级"))model=t;
    else if(n.equals("听写")||n.equals("语音对话"))mic=t;
    else others.put(t);
   }
   if(plus!=null){
    final JSONObject p=plus;Button b=pill("＋",GRAY,DARK,v->perform(p));b.setContentDescription(p.optString("text"));b.setTextSize(21);pad(b,1,0);add(toolrow,b,dp(42),dp(42),0,4);
   }
   if(model!=null){
    final JSONObject f=model;String ss=f.optString("text").replace("选择模型，当前 ","").replace("，推理等级 "," · ");
    Button b=pill(ss+"  ▾",0,DARK,v->perform(f));b.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);pad(b,6,4);add(toolrow,b,0,-2,1,3);
   }else add(toolrow,spacer(2),0,2,1,0);
   if(mic!=null)others.put(mic);
  Button more=pill("⋯",0,SECOND,v->choose("输入选项",others));more.setTextSize(22);pad(more,0,0);more.setContentDescription("输入选项");add(toolrow,more,dp(50),dp(42),0,3);
   sendBtn=pill("↑",accent(),WHITE,v->submit(true));sendBtn.setTextSize(22);pad(sendBtn,0,0);sendBtn.setContentDescription("发送消息");add(toolrow,sendBtn,dp(42),dp(42),0,0);
   sendBtn.setOnLongClickListener(v->{submit(false);return true;});
   editor.setOnEditorActionListener((v,action,event)->{if(action==android.view.inputmethod.EditorInfo.IME_ACTION_DONE){submit(false);hideKeyboard();return true;}return false;});
  }
  updateSend();
 }
 void updateSend(){
  if(sendBtn==null||editor==null||ui==null)return;
  boolean enabled=editor.length()>0||dirty;
  sendBtn.setEnabled(enabled);sendBtn.setAlpha(enabled?1f:.35f);
  sendBtn.setText(editor.length()==0&&dirty?"✓":"↑");
  if(dirty){
   composeState.setVisibility(View.VISIBLE);
   composeState.setText("草稿保存在本机  ·  长按箭头仅同步草稿");
  }else composeState.setVisibility(View.GONE);
 }
 void submit(boolean deliver){
  if(editor==null||field==null||blocking)return;
  JSONObject live=ui.optJSONObject("field");
  if(live==null||!fieldKey.equals(live.optString("key"))||!before.equals(live.optString("value"))){
   toast("电脑上的输入框已变化，草稿已保留");return;
  }
  String value=editor.getText().toString();
  if(value.trim().isEmpty())deliver=false;
  if(!dirty&&!deliver)return;
  if(!dirty){sendNow(ui,value);return;}
  boolean send=deliver;String scope=editorScope;
  request(obj("cmd","action","id",id,"key",fieldKey,"text",value,"before",before,"windowTitle",latest.optString("title"),"conversation",ui.optString("conversation")),d->{
   if(!editorScope.equals(scope)||editor==null||!editor.getText().toString().equals(value)){last="";return;}
   dirty=false;drafts.remove(scope);last="";render(d);
   if(send&&running)sendNow(d.optJSONObject("ui"),value);
   else toast("草稿已同步");
  });
 }
 void sendNow(JSONObject target,String value){
  if(target==null||target.optJSONObject("field")==null||target.optJSONObject("send")==null){toast("Mac 未提供发送按钮，已保留草稿");return;}
  JSONObject f=target.optJSONObject("field"),s=target.optJSONObject("send");
  if(!value.trim().equals(f.optString("value").trim())||!editorScope.equals(id+"#"+target.optString("title")+"#"+target.optString("conversation",""))){toast("会话或文字已变化，未发送");return;}
  request(obj("cmd","action","id",id,"key",s.optString("key"),"checkField",f.optString("key"),"before",f.optString("value"),"windowTitle",latest.optString("title"),"conversation",ui.optString("conversation")),d->{hideKeyboard();render(d);});
 }
 void record(JSONObject row){
  JSONArray cells=row.optJSONArray("cells");
  LinearLayout group=box(false);round(group,WHITE,14,0xffe5eaf3);pad(group,12,8);
  boolean first=true;
  for(int j=0;j<cells.length();j++){
   JSONObject cell=cells.optJSONObject(j);String value=cell.optString("text");
   if(!cell.optString("op").isEmpty()){
    if(cell.optString("op").matches("edit|range")||cell.optString("role").matches("AXCheckBox|AXSwitch|AXRadioButton")){
     group.addView(make(cell,false),-1,-2);
    }else group.addView(listAction(value,v->perform(cell)),-1,-2);
   }else if(!value.isEmpty()){
    TextView line=txt(value,first?16:14,first?DARK:SECOND,first);
    pad(line,5,5);line.setTextIsSelectable(true);group.addView(line,-1,-2);
   }
   first=false;
  }
  if(group.getChildCount()>0)add(content,group,-1,-2,0,8);
 }
 void recognizeWindow(){
  if(latest==null)return;
  String target=id;int pid=latest.optInt("pid");
  new AlertDialog.Builder(this).setTitle("识别当前窗口文字？")
   .setMessage("Mac 将在本机读取这个窗口的画面。识别出的文字可能包含私人内容，将发送到此设备。结果可能有误，点击前请核对。")
   .setNegativeButton("取消",null).setPositiveButton("识别",(dialog,i)->{
    if(!target.equals(id))return;
    request(obj("cmd","visual","id",target,"pid",pid),d->{
     if(!target.equals(id))return;
     LinearLayout l=panel("窗口文字 · "+name);
     JSONArray lines=d.optJSONArray("lines");if(lines==null)return;
     TextView hint=txt(lines.length()==0?"没有识别到文字":"轻点文字可请求点击相应位置。结果有效期 45 秒。",14,SECOND,false);
     pad(hint,12,8);l.addView(hint);
     l.addView(listAction("重新识别",v->recognizeWindow()));
     for(int j=0;j<lines.length();j++){
      JSONObject r=lines.optJSONObject(j);String text=r.optString("text");
      Button b=listAction(text,v->new AlertDialog.Builder(this).setTitle("点击这段文字的中心？")
       .setMessage(text+"\n\n文字识别无法判断实际按钮功能，请确认操作目标。")
       .setNegativeButton("取消",null).setPositiveButton("点击",(di,k)->{
        if(!target.equals(id))return;
        dismiss();
        request(obj("cmd","visual","id",target,"pid",pid,"visualKey",r.optString("key")),result->{last="";sync();});
       }).show());
      b.setMaxLines(20);l.addView(b,-1,-2);
     }
     showPanel(l);
    });
   }).show();
 }
 void commands(ArrayList<String> path, ArrayList<String> labels){
  if(latest==null)return;
  String target=id;int pid=latest.optInt("pid");
  request(obj("cmd","menu","id",target,"pid",pid,"path",new JSONArray(path)),data->{
   if(!target.equals(id))return;
   LinearLayout l=panel(labels.isEmpty()?name+" · Mac 菜单":TextUtils.join(" › ",labels));
   if(!path.isEmpty()){
    l.addView(listAction("‹  上一级",v->commands(new ArrayList<>(path.subList(0,path.size()-1)),new ArrayList<>(labels.subList(0,labels.size()-1)))));
    rule(l);
   }
   JSONArray entries=data.optJSONArray("commands");if(entries==null)return;
   if(entries.length()==0)l.addView(txt("当前没有可读取的菜单项",15,SECOND,false));
   for(int i=0;i<entries.length();i++){
    JSONObject c=entries.optJSONObject(i);String label=c.optString("text"),key=c.optString("key");
    Button b=listAction((c.optBoolean("marked")?"✓  ":"")+label+(c.optBoolean("nested")?"  ›":""),v->{
     if(c.optBoolean("nested")){
      ArrayList<String> next=new ArrayList<>(path),crumbs=new ArrayList<>(labels);
      next.add(key);crumbs.add(label);commands(next,crumbs);return;
     }
     new AlertDialog.Builder(this).setTitle("在 "+name+" 执行菜单操作？").setMessage(TextUtils.join(" › ",labels)+" › "+label)
       .setNegativeButton("取消",null).setPositiveButton("执行",(dialog,k)->{
        if(!target.equals(id)||latest==null||latest.optInt("pid")!=pid)return;
        request(obj("cmd","menu","id",target,"pid",pid,"path",new JSONArray(path),"execute",key,"title",label),
          result->{dismiss();last="";sync();});
       }).show();
    });
    if(!c.optBoolean("enabled")){b.setEnabled(false);b.setAlpha(.45f);}
    l.addView(b,-1,-2);
   }
   showPanel(l);
  });
 }
 String keySymbol(String label){
  switch(label){
   case "删除":case "Delete":return "⌫";
   case "全部清除":case "All Clear":return "AC";
   case "清除":case "Clear":return "C";
   case "加":case "Add":return "+";
   case "减":case "Subtract":return "−";
   case "乘":case "Multiply":return "×";
   case "除":case "Divide":return "÷";
   case "等于":case "Equals":return "=";
   case "百分比":case "Percent":return "%";
   case "更改正负号":return "±";
   case "点":case "Decimal":return ".";
   default:return label;
  }
 }
 void matrix(JSONObject block,boolean large){
  JSONArray lines=block.optJSONArray("lines");int cols=lines.optJSONArray(0).length();
  int digits=0;
  for(int i=0;i<lines.length();i++)for(int j=0;j<cols;j++)
   if(lines.optJSONArray(i).optJSONObject(j).optString("text").matches("[0-9]"))digits++;
  boolean numeric=digits>=9;
  Configuration config=getResources().getConfiguration();
  int available=(config.screenHeightDp-285)/lines.length()-10;
  int keyHeight=large?Math.max(56,Math.min(150,Math.min(available,(config.screenWidthDp-40)/cols))):56;
  LinearLayout keys=box(false);pad(keys,3,4);
  for(int i=0;i<lines.length();i++){
   LinearLayout row=box(true);JSONArray cells=lines.optJSONArray(i);
   for(int j=0;j<cells.length();j++){
    JSONObject c=cells.optJSONObject(j);String name=c.optString("text");
    String symbol=numeric?keySymbol(name):name;
    boolean accent=numeric&&symbol.matches("[+−×÷=]");
    int bg=accent?(symbol.equals("=")?BLUE:0xffdce8ff):numeric&&!symbol.matches("[0-9.]")?0xffe2e7ef:WHITE;
    Button b=pill(symbol,bg,symbol.equals("=")?WHITE:accent?BLUE:DARK,v->perform(c));
    b.setContentDescription(name);b.setTooltipText(name);b.setTextSize(symbol.length()<=2?(keyHeight>=92?29:22):14);
    b.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));pad(b,2,6);
    if(symbol.length()>2){b.setSingleLine(false);b.setMaxLines(2);}
    b.setEnabled(!c.optString("op").isEmpty());if(!b.isEnabled())b.setAlpha(.45f);
    b.setMinimumHeight(dp(keyHeight));b.setMinHeight(dp(keyHeight));
    add(row,b,0,-1,1,j==cols-1?0:9);
   }
   add(keys,row,-1,-2,0,i==lines.length()-1?0:9);
  }
  if(cols>5){
   HorizontalScrollView sc=new HorizontalScrollView(this);sc.setFillViewport(true);
   sc.addView(keys,dp(cols*68),-2);add(content,sc,-1,-2,0,12);
  }else add(content,keys,-1,-2,0,12);
 }
 boolean appMenu(String key,String label){
  if(blocking||!id.isEmpty())return true;
  hideKeyboard();
  request(obj("cmd","appState","id",key),state->{
   if(!id.isEmpty())return;
   LinearLayout menu=panel(label);
   menu.addView(listAction("打开应用",v->{dismiss();open(key,label);}));
   if(state.optBoolean("running")){
    int pid=state.optInt("pid");
    Button exit=listAction("关闭应用",v->{
     dismiss();
     new AlertDialog.Builder(this).setTitle("关闭 "+label+"？")
      .setMessage("将请求 Mac 退出该应用的全部窗口。若有未保存的内容，请在弹窗中处理。")
      .setNegativeButton("取消",null).setPositiveButton("关闭应用",(d,i)->{
       if(!id.isEmpty())return;
       request(obj("cmd","quit","fromHome",true,"id",key,"pid",pid),reply->{
        toast("已请求关闭 "+label);monitor.catalog="";
       });
      }).show();
    });exit.setTextColor(0xffb13a29);menu.addView(exit);
   }else{TextView idle=txt("应用未运行",14,SECOND,false);pad(idle,16,12);menu.addView(idle);}
   showPanel(menu);
  });
  return true;
 }
 void finishRemote(){
  if(latest==null||id.isEmpty())return;
  int pid=latest.optInt("pid");
  String target=id;
  new AlertDialog.Builder(this).setTitle("退出 "+name+"？")
   .setMessage("将请求 Mac 退出这个应用的所有窗口。未保存的内容由应用提示处理。")
   .setNegativeButton("取消",null).setPositiveButton("退出应用",(di,k)->{
    if(!target.equals(id)||latest==null||latest.optInt("pid")!=pid)return;
    request(obj("cmd","quit","id",target,"pid",pid),r->{
     if(r.optBoolean("closed")){toast("已退出 "+name);home();}
     else{toast("已请求退出，请留意保存提示");last="";sync();}
    });
   }).show();
 }
 void controlFinder(){
  JSONArray all=ui.optJSONArray("controls");LinearLayout l=panel("窗口控件");
  EditText e=new EditText(this);e.setHint("搜索操作或输入框");e.setSingleLine();l.addView(e);
  LinearLayout result=box(false);l.addView(result,-1,-2);
  e.addTextChangedListener(new TextWatcher(){
   public void beforeTextChanged(CharSequence a,int b,int c,int d){}
   public void onTextChanged(CharSequence a,int b,int c,int d){}
   public void afterTextChanged(Editable a){
    result.removeAllViews();String q=a.toString().trim().toLowerCase(Locale.ROOT);
    for(int i=0;i<all.length()&&result.getChildCount()<100;i++){
     JSONObject r=all.optJSONObject(i);String n=r.optString("text");
     if(!n.toLowerCase(Locale.ROOT).contains(q))continue;
     if(r.optString("op").equals("edit")||r.optString("op").equals("range")){
      if(!r.optString("key").equals(fieldKey))result.addView(make(r,false));
     }else result.addView(listAction(n,v->{dismiss();perform(r);}),-1,-2);
    }
   }
  });e.setText("");showPanel(l);
 }
 void toolOptions(LinearLayout l){
  if(ui==null||latest==null)return;
  JSONArray windows=latest.optJSONArray("windows");
  if(windows!=null&&windows.length()>1){
   l.addView(listAction("切换窗口   ·   "+windows.length(),v->{
    LinearLayout panel=panel("窗口");
    for(int i=0;i<windows.length();i++){
     JSONObject w=windows.optJSONObject(i);String t=w.optString("title");
     panel.addView(listAction((w.optBoolean("active")?"✓  ":"")+(t.isEmpty()?"窗口 "+(i+1):t),x->{dismiss();request(obj("cmd","action","id",id,"window",w.optString("key")),this::render);}));
    }
    showPanel(panel);
   }));
  }
  l.addView(listAction("Mac 菜单栏",v->commands(new ArrayList<>(),new ArrayList<>())));
  l.addView(listAction("搜索窗口控件",v->controlFinder()));
  l.addView(listAction("识别窗口文字",v->recognizeWindow()));
  JSONObject panes=ui.optJSONObject("panes");
  for(String pane:new String[]{"nav","main"})if(panes!=null&&panes.has(pane)){
   LinearLayout line=box(true);String part=pane.equals("nav")?"侧栏":"正文";
   for(boolean up:new boolean[]{true,false}){
    Button scroll=pill(part+(up?" 上一页":" 下一页"),GRAY,DARK,v->{
     dismiss();request(obj("cmd","action","id",id,"scroll",panes.optString(pane),"up",up),this::render);
    });add(line,scroll,0,-2,1,4);
   }
   add(l,line,-1,-2,0,8);
  }
  Button exit=listAction("退出 "+name,v->{dismiss();finishRemote();});exit.setTextColor(0xffb0232b);l.addView(exit,-1,-2);
  rule(l);
 }
 void address(JSONObject r){
  EditText url=new EditText(this);url.setText(r.optString("value"));url.setSingleLine();url.setSelectAllOnFocus(true);
  url.setInputType(android.text.InputType.TYPE_CLASS_TEXT|android.text.InputType.TYPE_TEXT_VARIATION_URI);
  LinearLayout form=box(false);pad(form,18,12);form.addView(url);
  new AlertDialog.Builder(this).setTitle("网址").setView(form).setNegativeButton("取消",null).setPositiveButton("前往",(d,i)->{
   String loc=url.getText().toString().trim();
   if(!loc.matches("(?i)^https?://[^ ]+$")){toast("请输入 http 或 https 网址");return;}
   act(r,"text",loc,"before",r.optString("value"),"go",true);
  }).show();
 }
 LinearLayout browserBar;
 void browser(JSONObject model){
  if(browserBar!=null){stage.removeView(browserBar);browserBar=null;}
  JSONObject r=model.optJSONObject("address");if(r==null)return;
  browserBar=box(true);pad(browserBar,8,6);stage.addView(browserBar,0,new LinearLayout.LayoutParams(-1,-2));
  JSONArray tools=model.optJSONArray("tools");
  for(int i=0;i<tools.length();i++){
   JSONObject b=tools.optJSONObject(i);String n=b.optString("text");
   if(!n.matches("返回|前进|重新加载|后退|Back|Forward|Reload"))continue;
   Button k=pill(n.matches("返回|后退|Back")?"‹":n.matches("前进|Forward")?"›":"↻",0,DARK,v->perform(b));
   k.setTextSize(22);k.setContentDescription(n);k.setEnabled(!b.optString("op").isEmpty());if(!k.isEnabled())k.setAlpha(.3f);pad(k,0,0);add(browserBar,k,dp(40),dp(44),0,0);
  }
  String val=r.optString("value");Button location=pill(val.isEmpty()?r.optString("label"):val,GRAY,DARK,v->address(r));
  location.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);add(browserBar,location,0,dp(44),1,2);
 }
 void sections(JSONArray rows){
  LinearLayout group=null;int previous=-10000;
  for(int i=0;i<rows.length();i++){
   JSONObject r=rows.optJSONObject(i);String role=r.optString("role"),s=r.optString("text"),op=r.optString("op");
   if(r.optString("type").equals("matrix")){matrix(r,rows.length()<=2);group=null;continue;}
   if(i+1<rows.length()&&rows.optJSONObject(i+1).optString("type").equals("matrix")&&role.equals("AXStaticText")&&op.isEmpty()){
    TextView number=txt(s,s.length()<=10?50:30,DARK,false);number.setGravity(Gravity.END|Gravity.BOTTOM);
    number.setMinHeight(dp(Math.max(86,Math.min(200,getResources().getConfiguration().screenHeightDp/5))));
    number.setTextIsSelectable(true);number.setPadding(dp(14),dp(10),dp(54),dp(24));add(content,number,-1,-2,0,8);continue;
   }
   if(r.optString("type").equals("record")){record(r);group=null;continue;}
   if(role.equals("AXHeading")&&op.isEmpty()){
    TextView head=txt(s,21,DARK,true);pad(head,4,9);add(content,head,-1,-2,0,4);group=null;continue;
   }
   int yy=r.optInt("y"),height=r.optInt("h");
   boolean separate=group==null||yy-previous>35||yy-previous< -120;
   if(separate){group=box(false);round(group,WHITE,15,0xffe7ebf3);pad(group,8,6);add(content,group,-1,-2,0,12);}
   previous=yy+height;
   if(op.isEmpty()&&(role.equals("AXStaticText")||role.equals("AXValueIndicator")||role.equals("AXProgressIndicator"))){
    TextView t=txt(s,s.length()>70?16:15,s.length()>35?SECOND:DARK,false);t.setTextIsSelectable(true);pad(t,9,8);
    if(i+1<rows.length()){
     JSONObject p=rows.optJSONObject(i+1);
     if(p.optString("role").equals("AXStaticText")&&p.optString("op").isEmpty()&&p.optInt("x")>r.optInt("x")+r.optInt("w")-2&&Math.abs(p.optInt("y")-yy)<6&&s.length()<20){
      LinearLayout line=box(true);TextView val=txt(p.optString("text"),14,SECOND,false);val.setTextIsSelectable(true);val.setGravity(Gravity.END);pad(val,8,9);
      add(line,t,0,-2,1,4);add(line,val,0,-2,1.3f,0);group.addView(line,-1,-2);i++;continue;
     }
    }
    group.addView(t,-1,-2);continue;
   }
   if(group.getChildCount()>0)rule(group);
   if(role.matches("AXCheckBox|AXRadioButton|AXSwitch")||op.matches("edit|range")){
    View v=make(r,false);pad(v,10,9);add(group,v,-1,-2,0,1);continue;
   }
   if(op.isEmpty()){
    TextView off=txt(s,15,SECOND,false);off.setAlpha(.68f);pad(off,9,12);group.addView(off);continue;
   }
   LinearLayout item=box(true);item.setMinimumHeight(dp(50));pad(item,10,9);
   item.setOnClickListener(v->perform(r));round(item,WHITE,9,0);
   TextView n=txt(s,15,role.equals("AXLink")?BLUE:DARK,false);add(item,n,0,-2,1,10);
   String val=r.optString("value");if(!val.isEmpty()&&!val.equals(s)){TextView t=txt(val,14,SECOND,false);cut(t,2);t.setMaxWidth(dp(122));add(item,t,-2,-2,0,8);}
   item.addView(txt(role.equals("AXLink")?"↗":role.equals("AXPopUpButton")?"⌄":"›",18,SECOND,false));
   group.addView(item,-1,-2);
  }
  if(rows.length()==0){
   add(content,txt("当前窗口没有公开正文，可浏览 Mac 菜单或在 Mac 本机识别窗口文字。",16,SECOND,false),-1,-2,0,12);
   add(content,listAction("Mac 菜单栏",v->commands(new ArrayList<>(),new ArrayList<>() )),-1,-2,0,10);
   add(content,listAction("识别窗口文字",v->recognizeWindow()),-1,-2,0,10);
  }
 }
 void chatItems(JSONArray items){
  for(int i=0;i<items.length();i++){
   JSONObject r=items.optJSONObject(i);String type=r.optString("type"),s=r.optString("text");
   if(type.equals("table")){
    HorizontalScrollView hs=new HorizontalScrollView(this);LinearLayout cells=box(false);hs.addView(cells);JSONArray data=r.optJSONArray("cells");
    for(int j=0;j<data.length();j++){
     LinearLayout tr=box(true);JSONArray row=data.optJSONArray(j);tr.setBackgroundColor(j%2==0?GRAY:WHITE);
     for(int k=0;k<row.length();k++){TextView v=txt(row.optString(k),14,DARK,j==0);v.setTextIsSelectable(true);pad(v,10,8);add(tr,v,dp(152),-2,0,0);}cells.addView(tr);
    }
    add(content,hs,-1,-2,0,14);
   }else if(type.equals("reactions")){
    HorizontalScrollView h=new HorizontalScrollView(this);LinearLayout buttons=box(true);h.addView(buttons);JSONArray arr=r.optJSONArray("buttons");
    for(int j=0;j<arr.length();j++){
     JSONObject b=arr.optJSONObject(j);String n=b.optString("text");String ic=symbol(n);
     Button btn=pill(ic.isEmpty()?n:ic,0,SECOND,v->perform(b));btn.setContentDescription(n);btn.setTooltipText(n);
     if(!ic.isEmpty())btn.setTextSize(17);
     add(buttons,btn,-2,dp(42),0,1);
    }
    add(content,h,-1,-2,0,14);
   }else if(type.equals("heading")){
    TextView head=txt(s,19,DARK,true);head.setTextIsSelectable(true);pad(head,0,7);add(content,head,-1,-2,0,6);
   }else if(type.equals("prose")||type.equals("time")){
    boolean user=r.optBoolean("user"),time=type.equals("time");
    TextView text=txt((r.optBoolean("bullet")?"•  ":"")+s,time?12:16,time?SECOND:DARK,false);
    text.setTextIsSelectable(true);text.setLineSpacing(dp(4),1.07f);text.setMaxWidth(dp(490));
    if(user&&!time){round(text,0xffe9f1ff,19,0);pad(text,16,12);}
    if(user||time){
     LinearLayout h=box(true);h.setGravity(Gravity.END);pad(h,0,time?0:7);h.addView(text,-2,-2);add(content,h,-1,-2,0,6);
    }else add(content,text,-1,-2,0,11);
    JSONArray links=r.optJSONArray("links");if(links!=null)for(int j=0;j<links.length();j++){JSONObject link=links.optJSONObject(j);add(content,pill("打开链接 ↗",GRAY,BLUE,v->perform(link)),-2,-2,0,6);}
   }else if(!s.isEmpty()){
    View v=make(r,false);
    if(v instanceof Button){round(v,GRAY,12,0);((Button)v).setTextColor(SECOND);}
    add(content,v,-2,-2,0,7);
   }
  }
 }
 void mobile(JSONObject d,JSONObject model){
  boolean chat=model.optString("mode").equals("chat"),manager=!chat;
  String page=model.optString("title");boolean same=ui!=null&&page.equals(ui.optString("title"));
  int sy=right.getScrollY(),sx=left.getScrollY();boolean follow=content.getHeight()-sy-right.getHeight()<dp(64);
  ui=model;latest=d;JSONArray rows=ui.optJSONArray("items"),ns=ui.optJSONArray("nav");
  handleMenu(ui.optJSONArray("menu"));
  if(manager){
   String heading="";for(int i=0;i<rows.length();i++)if(rows.optJSONObject(i).optString("role").equals("AXHeading")){heading=rows.optJSONObject(i).optString("text");break;}
   for(int i=0;i<ns.length();i++){String n=ns.optJSONObject(i).optString("text");if(!n.isEmpty()&&heading.startsWith(n))currentPage=n;}

  }
  for(int i=0;i<ns.length();i++){JSONObject n=ns.optJSONObject(i);if(n.optBoolean("selected"))currentPage=n.optString("text");}
  header(chat&&!page.isEmpty()?page:name,ns.length()>0);
  title.setOnClickListener(v->{if(!page.isEmpty())new AlertDialog.Builder(this).setTitle(name).setMessage(page).setPositiveButton("关闭",null).show();});
  String sig=model.optString("navID")+currentPage;
  if(!sig.equals(navSignature)){navSignature=sig;navigation(model);left.post(()->left.scrollTo(0,sx));}
  mobileLayout();stage.setBackgroundColor(manager?GRAY:WHITE);
  if(tabs!=null)stage.removeView(tabs);tabs=null;
  JSONArray ts=model.optJSONArray("tabs");if(ts.length()>0){
   tabs=new HorizontalScrollView(this);tabs.setFillViewport(true);tabs.setHorizontalScrollBarEnabled(false);
   LinearLayout track=box(true);pad(track,10,5);tabs.addView(track,-2,-2);
   stage.addView(tabs,0,new LinearLayout.LayoutParams(-1,-2));
   for(int i=0;i<ts.length();i++){
    JSONObject t=ts.optJSONObject(i);boolean active=t.optBoolean("selected");
    Button chip=pill(t.optString("text"),active?TINT:0,active?BLUE:SECOND,v->perform(t));pad(chip,11,6);
    chip.setSelected(active);chip.setSingleLine(true);chip.setEnabled(!t.optString("op").isEmpty());
    add(track,chip,-2,dp(46),1,3);
    HorizontalScrollView holder=tabs;
    if(active)chip.post(()->holder.scrollTo(Math.max(0,chip.getLeft()-(holder.getWidth()-chip.getWidth())/2),0));
   }
  }
  browser(model);mobileComposer(model);
  String bodyID=model.optString("bodyID")+currentPage;
  if(same&&bodySignature.equals(bodyID))return;
  bodySignature=bodyID;
  content.removeAllViews();pad(content,padX(),manager?24:14);
  if(chat)chatItems(rows);else sections(rows);
  if(d.optBoolean("limited"))content.addView(txt("桌面尚有内容未加载",13,SECOND,false));
  right.post(()->right.scrollTo(0,chat&&(!same||follow)?content.getHeight():same?sy:0));
 }
 void open(String key,String text){
  if(blocking)return;
  boolean picture=getSharedPreferences("mode",0).getBoolean(key,true);
  request(obj("cmd","open","id",key,"picture",picture),d->{
   if(picture&&!d.has("rows")){id=key;name=text;latest=null;showWindow();return;}
   selected="";id=key;header(text,false);right.scrollTo(0,0);name=text;title.setText(name);tab.setVisibility(View.VISIBLE);last="";render(d);});
 }
 void layoutPanes(){
  boolean has=!id.isEmpty()&&nav.getChildCount()>0;
  left.setVisibility(has&&(wide()||showLeft)?View.VISIBLE:View.GONE);
  left.getLayoutParams().width=wide()?dp(244):-1;
  stage.setVisibility(has&&!wide()&&showLeft?View.GONE:View.VISIBLE);
  left.requestLayout();
 }
 void act(JSONObject r,Object... extra){
  if(blocking)return;
  if(ui!=null){
   JSONArray ns=ui.optJSONArray("nav");
   for(int i=0;i<ns.length();i++)if(ns.optJSONObject(i)==r){
    if(!currentPage.isEmpty()&&!currentPage.equals(r.optString("text"))&&pendingPage.isEmpty())history.push(currentPage);
    pendingPage="";
    currentPage=r.optString("text");
   }
  }
  JSONObject payload=obj("cmd","action","id",id,"key",r.optString("key"));
  try{for(int i=0;i<extra.length;i+=2)payload.put((String)extra[i],extra[i+1]);}catch(Exception ex){return;}
  request(payload,d->{
   if(r.optString("key").equals(fieldKey)){dirty=false;fieldKey="";toast("已写回 Mac");}
   if(r.optBoolean("side")||r.optString("role").equals("AXRow"))selected=text(r);
   showLeft=false;if(ui!=null)mobileLayout();last="";render(d);
  });
 }
 String text(JSONObject r){
  String label=r.optString("label"),value=r.optString("value");
  if(r.optString("role").equals("AXStaticText"))return value.isEmpty()?label:value;
  return label.isEmpty()?value:label;
 }
 View make(JSONObject r,boolean side){
  String s=text(r),role=r.optString("role"),op=r.optString("op"),value=r.optString("value");
  boolean selected=r.optBoolean("selected")||(side&&s.equals(this.selected));
  if(op.equals("edit")){
   LinearLayout l=box(false);
   if(!r.optString("label").isEmpty())l.addView(label(r.optString("label"),13,MUTED,false));
   Button b=button(value.isEmpty()?"点击输入":value,false,v->{
    EditText e=new EditText(this);e.setText(value);e.setSelection(value.length());
    new AlertDialog.Builder(this).setTitle(r.optString("label")).setView(e).setNegativeButton("取消",null).setPositiveButton("写回 Mac",(di,x)->act(r,"before",value,"text",e.getText().toString())).show();
   });
   b.setGravity(Gravity.CENTER_VERTICAL|Gravity.START);l.addView(b,-1,-2);return l;
  }
  if(op.equals("range")){
   LinearLayout l=box(false);l.addView(label(s,14,INK,false));SeekBar seek=new SeekBar(this);
   double lo=r.optDouble("min",0),hi=r.optDouble("max",1);
   seek.setMax(1000);seek.setProgress((int)(1000*(r.optDouble("value",lo)-lo)/Math.max(.001,hi-lo)));
   seek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){public void onProgressChanged(SeekBar v,int i,boolean u){}public void onStartTrackingTouch(SeekBar v){}public void onStopTrackingTouch(SeekBar v){act(r,"number",lo+(hi-lo)*v.getProgress()/1000.);}});
   l.addView(seek,-1,dp(46));return l;
  }
  if(role.equals("AXCheckBox")||role.equals("AXRadioButton")||role.equals("AXSwitch")){
   CompoundButton b=role.equals("AXRadioButton")?new RadioButton(this):new Switch(this);
   b.setText(s);b.setChecked("1".equals(value)||selected);b.setEnabled(!op.isEmpty());b.setTextColor(INK);b.setMinHeight(dp(46));b.setOnClickListener(v->{b.setChecked("1".equals(value)||selected);perform(r);});return b;
  }
  if(!op.isEmpty()){
   Button b=button(s,selected||s.matches("新聊天|新建会话|发送消息|发送|Send|开始使用"),v->{
    if(dirty&&s.matches("发送消息|发送|Send")){toast("请先写回草稿");return;}
    if(s.matches(".*(删除|清空|发送|批准|允许|归档|运行|支付|Send|Delete|Approve).*")){
     new AlertDialog.Builder(this).setTitle("确认在 Mac 执行？").setMessage(s).setPositiveButton("确认",(di,x)->act(r)).setNegativeButton("取消",null).show();
    }else act(r);
   });
   b.setGravity(Gravity.CENTER_VERTICAL|Gravity.START);b.setMaxLines(side?2:5);b.setEllipsize(TextUtils.TruncateAt.END);return b;
  }
  boolean heading=role.equals("AXHeading");
  TextView t=label(s,heading?21:side?14:16,heading?INK:side?MUTED:INK,heading);
  pad(t,11,heading?11:6);if(!side){t.setTextIsSelectable(true);if(!heading&&s.length()>45){paint(t,WHITE,12);pad(t,14,13);}}
  return t;
 }
 void render(JSONObject d){
  JSONArray arr=d.optJSONArray("rows");if(arr==null)return;
  String sig=d.optString("digest");if(sig.isEmpty())sig=arr.toString()+d.optString("title");
  if(sig.equals(last))return;last=sig;
  if(d.has("ui")){mobile(d,d.optJSONObject("ui"));return;}
  if(d.optBoolean("modal")){sync();return;}
 }
}
