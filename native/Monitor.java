package local.palmdesk.client;

import android.app.*;
import android.content.*;
import android.os.*;
import android.provider.Settings;
import java.util.*;
import java.util.concurrent.*;
import org.json.*;

final class Monitor {
 final Main m;
 final SharedPreferences prefs;
 final NotificationManager nm;
 final ExecutorService io=Executors.newSingleThreadExecutor();
 final LinkedHashMap<String,JSONObject> watches=new LinkedHashMap<>(),dialogs=new LinkedHashMap<>();
 final LinkedHashMap<String,JSONObject> receipts=new LinkedHashMap<>();
 final Set<String> deferred=new HashSet<>();
 final String secret=UUID.randomUUID().toString();
 boolean enabled,inFlight,serving,offline,acting;
 String shown="",statusKey="",catalog="";
 int failures;
 long lastCatalog;
 final Runnable timer=this::poll;
 Monitor(Main host){
  m=host;prefs=m.getSharedPreferences("monitor",0);nm=m.getSystemService(NotificationManager.class);
  WatchService.channels(m);
  try{
   JSONArray a=new JSONArray(prefs.getString("watches","[]"));
   for(int i=0;i<a.length();i++){JSONObject w=a.getJSONObject(i);w.remove("revision");w.remove("stable");w.remove("state");watches.put(key(w),w);}
  }catch(Exception ignored){}
 }
 static String key(JSONObject w){return w.optString("id")+"#"+w.optInt("pid")+"#"+w.optInt("window");}
 static void put(JSONObject o,String k,Object v){try{o.put(k,v);}catch(JSONException ignored){}}
 static String label(String state){
  switch(state){
   case "busy":return "任务中";
   case "approval":return "需要审批或确认";
   case "question":return "需要补充信息";
   case "done":return "本轮回复完成";
   case "missing":return "窗口不可见";
   case "unknown":return "等待窗口内容";
   default:return "正在关注";
  }
 }
 void save(){
  JSONArray a=new JSONArray();
  for(JSONObject w:watches.values())a.put(Main.obj("id",w.optString("id"),"name",w.optString("name"),"pid",w.optInt("pid"),"window",w.optInt("window"),
    "done",w.optBoolean("done",true),"approval",w.optBoolean("approval",true),"question",w.optBoolean("question",true)));
  prefs.edit().putString("watches",a.toString()).apply();changed();
 }
 void attach(boolean supported){
  enabled=supported;offline=false;failures=0;catalog="";deferred.clear();dialogs.clear();
  if(!enabled){stopService();return;}
  if(!m.running&&serving){m.handler.removeCallbacks(timer);m.handler.post(timer);}
  resume();
 }
 void resume(){
  if(!enabled||!m.running||m.token.isEmpty())return;
  if(prefs.getBoolean("background",true)&&nm.areNotificationsEnabled()&&!serving){
   try{WatchService.owner=this;m.startForegroundService(new Intent(m,WatchService.class));serving=true;}
   catch(Exception e){WatchService.owner=null;m.toast("后台提醒不可用，请检查通知设置");}
  }else if(!nm.areNotificationsEnabled()&&serving)stopService();
  m.handler.removeCallbacks(timer);m.handler.post(timer);
 }
 void background(boolean on){
  prefs.edit().putBoolean("background",on).apply();
  if(!on){stopService();changed();return;}
  if(Build.VERSION.SDK_INT>=33&&m.checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=0){
   m.requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},77);
  }else if(!nm.areNotificationsEnabled())settings();else resume();
 }
 void settings(){
  m.startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE,m.getPackageName()));
 }
 void stopService(){
  if(WatchService.owner==this){WatchService.owner=null;m.stopService(new Intent(m,WatchService.class));}
  serving=false;statusKey="";
 }
 void destroy(){
  enabled=false;m.handler.removeCallbacks(timer);stopService();io.shutdownNow();
 }
 void changed(){
  if(m.dashboard!=null)m.dashboard.update();
  JSONObject focus=primary();
  String k=offline+"|"+watches.size()+"|"+dialogs.size()+"|"+receipts.size()+"|"+(focus==null?"":key(focus)+focus.optString("state"));
  if(serving&&!statusKey.equals(k)){statusKey=k;nm.notify(WatchService.LIVE,status());}
 }
 JSONObject primary(){
  JSONObject first=null;
  for(JSONObject w:watches.values()){
   if(first==null||w.optString("state").equals("busy"))first=w;
   if(Arrays.asList("approval","question").contains(w.optString("state")))return w;
  }
  return first;
 }
 PendingIntent tap(String ref){
  Intent i=new Intent(m,Main.class).setAction(secret+ref).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP|Intent.FLAG_ACTIVITY_CLEAR_TOP);
  return PendingIntent.getActivity(m,0,i,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
 }
 PendingIntent action(String name,String ref){
  Intent i=new Intent(m,WatchService.class).setAction(name).putExtra("receipt",ref);
  return PendingIntent.getService(m,ref.hashCode(),i,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
 }
 Notification status(){
  JSONObject w=primary();
  String headline=offline?"掌桌 · 连接中断":w==null?"掌桌 · Mac 已连接":w.optString("name")+" · "+label(w.optString("state"));
  String sub=offline?"打开掌桌重新连接":watches.size()+" 个关注窗口   ·   "+dialogs.size()+" 个弹窗   ·   "+receipts.size()+" 条未读";
  if(!offline&&w!=null&&!w.optString("preview").isEmpty()&&Arrays.asList("approval","question","done").contains(w.optString("state")))sub=w.optString("preview");
  Notification.Builder b=new Notification.Builder(m,WatchService.QUIET).setSmallIcon(WatchService.bell(m)).setColor(0xff078674)
    .setContentTitle(headline).setContentText(sub).setOnlyAlertOnce(true).setOngoing(true).setShowWhen(false)
    .setContentIntent(tap("focus")).setVisibility(Notification.VISIBILITY_PRIVATE)
    .addAction(new Notification.Action.Builder(null,"停止后台提醒",action("stop","")).build());
  if(!offline&&w!=null&&"busy".equals(w.optString("state")))
   b.setWhen(w.optLong("busyAt",System.currentTimeMillis())).setShowWhen(true).setUsesChronometer(true).setProgress(0,0,true);
  return b.build();
 }
 void mark(String ref){
  if(ref==null)return;
  receipts.remove(ref);nm.cancel(ref,411);changed();
 }
 static String original(JSONObject target){
  LinkedHashSet<String> lines=new LinkedHashSet<>();
  String title=target.optString("title").trim();
  if(!title.isEmpty()&&!title.equals(target.optString("source")))lines.add(title);
  JSONArray text=target.optJSONArray("lines");
  if(text!=null)for(int i=0;i<text.length();i++){
   String line=text.optString(i).trim();
   if(!line.isEmpty()&&!line.equals(target.optString("source")))lines.add(line);
  }
  if(lines.isEmpty())return target.optString("preview").trim();
  return android.text.TextUtils.join("\n",lines);
 }
 void emit(String title,JSONObject target,String event){
  String body=original(target);
  if(body.isEmpty())body=event.isEmpty()?"轻触返回关注窗口":"轻触查看 Mac 提示";
  String headline=target.optString("name")+" · "+title;
  if(!event.isEmpty()){
   String[] parts=body.split("\\n",2);
   if(parts.length==2&&parts[0].length()<=72){
    headline=target.optBoolean("banner")?parts[0]:target.optString("name")+" · "+parts[0];
    body=parts[1];
   }else if(target.optBoolean("banner"))headline="Mac 通知";
  }
  String ref=UUID.randomUUID().toString();
  JSONObject r=Main.obj("title",title,"target",target,"event",event,"body",body,"headline",headline,"at",System.currentTimeMillis());
  receipts.put(ref,r);
  if(receipts.size()>24)mark(receipts.keySet().iterator().next());
  if(m.running){
   if(event.isEmpty())m.toast(headline+"\n"+body.substring(0,Math.min(100,body.length())));
  }else if(serving&&nm.areNotificationsEnabled()){
   boolean strong=prefs.getBoolean("strong",true);
   Notification.Builder b=new Notification.Builder(m,strong?WatchService.LOUD:WatchService.NORMAL)
    .setSmallIcon(WatchService.bell(m)).setContentTitle(headline)
    .setContentText(body).setStyle(new Notification.BigTextStyle().bigText(body).setSummaryText("掌桌 · 点击返回窗口")).setColor(0xffaf7123)
    .setCategory(Notification.CATEGORY_REMINDER).setAutoCancel(true).setVisibility(Notification.VISIBILITY_PRIVATE)
    .setContentIntent(tap(ref)).addAction(new Notification.Action.Builder(null,"已阅",action("read",ref)).build());
   nm.notify(ref,411,b.build());
  }
 }
 boolean intent(Intent i){
  String a=i.getAction();
  if(a==null||!a.startsWith(secret))return false;
  String ref=a.substring(secret.length());i.setAction(null);
  handle(ref);return true;
 }
 void defer(String ref,int left){
  m.handler.postDelayed(()->{
   if(m.isDestroyed())return;
   if(m.running&&!m.blocking)handle(ref);
   else if(left>0)defer(ref,left-1);
  },250);
 }
 void handle(String ref){
  if(m.blocking||!m.running){defer(ref,24);return;}
  if(ref.equals("focus")){
   if(!dialogs.isEmpty()){reveal(dialogs.keySet().iterator().next());return;}
   if(primary()!=null)jump(primary());else m.dashboard.settings();
   return;
  }
  JSONObject receipt=receipts.get(ref);
  if(receipt==null)return;
  String event=receipt.optString("event");mark(ref);
  if(!event.isEmpty()&&dialogs.containsKey(event)){reveal(event);return;}
  JSONObject t=receipt.optJSONObject("target");
  if(t.optBoolean("system"))m.toast("这条系统提示已结束");else jump(t);
 }
 void reveal(String event){
  m.dismiss();deferred.remove(event);shown="";
  if(m.alert!=null){m.alert.setOnDismissListener(null);m.alert.dismiss();}
  showDialog(dialogs.get(event));
 }
 void jump(JSONObject t){
  if(m.blocking||t==null)return;
  int pid=t.optInt("pid"),win=t.optInt("window");
  String key=t.optString("id"),name=t.optString("name");
  if(key.isEmpty()||pid<=0||t.optBoolean("system")){m.toast("请在 Mac 查看此系统窗口");return;}
  m.dismiss();
  if(m.live!=null&&m.id.equals(key)&&m.latest!=null&&(win==0||win==m.latest.optInt("window")))return;
  m.home();
  if(m.blocking)return;
  m.request(Main.obj("cmd","open","id",key,"targetPid",pid,"targetWindow",win,"picture",true),d->{
   m.id=key;m.name=name;m.latest=null;m.showWindow();
  });
 }
 void poll(){
  if(!enabled||m.isDestroyed()||(!m.running&&!serving))return;
  m.handler.removeCallbacks(timer);m.handler.postDelayed(timer,m.running?1550:2400);
  if(acting||inFlight)return;
  if(m.token.isEmpty()){
   if(serving&&!m.running&&m.network!=null&&m.retryLink&&!m.waiting&&SystemClock.elapsedRealtime()>=m.retryAt)m.joinRoute(0);
   return;
  }
  inFlight=true;
  int ver=m.epoch;
  String token=m.token;Transport route=m.transport;
  JSONArray list=new JSONArray();
  for(JSONObject w:watches.values())list.put(Main.obj("id",w.optString("id"),"pid",w.optInt("pid"),"window",w.optInt("window")));
  JSONObject q=Main.obj("cmd","monitor","active",m.id,"watch",list);
  io.execute(()->{
   JSONObject reply=null;
   try{reply=m.post(route,q,token);}catch(Exception ignored){}
   final JSONObject packet=reply;
   m.handler.post(()->{
    inFlight=false;
    if(!enabled||m.isDestroyed()||ver!=m.epoch||acting)return;
    if(packet==null||!packet.has("dialogs")){
     if(++failures>=3){
      offline=true;changed();
      if(serving&&!m.running&&m.network!=null&&!m.waiting&&!m.blocking)m.recover();
     }return;
    }
    offline=false;failures=0;accept(packet);
   });
  });
 }
 void accept(JSONObject packet){
  JSONArray opened=packet.optJSONArray("running");
  if(opened!=null&&m.apps!=null&&!m.blocking&&m.running&&!catalog.equals(opened.toString())){
   catalog=opened.toString();
   Set<String> ids=new HashSet<>();
   for(int i=0;i<opened.length();i++)ids.add(opened.optString(i));
   boolean modified=false;
   for(int i=0;i<m.apps.length();i++){
    JSONObject item=m.apps.optJSONObject(i);
    boolean open=ids.remove(item.optString("id"));
    if(item.optBoolean("running")!=open){put(item,"running",open);modified=true;}
   }
   if(modified&&m.id.isEmpty()&&m.filter!=null)m.gridApps(m.filter.getText().toString().trim().toLowerCase());
   if(!ids.isEmpty()&&!m.id.isEmpty())catalog="";
   if(m.id.isEmpty()&&!ids.isEmpty()&&SystemClock.elapsedRealtime()-lastCatalog>12000&&m.filter!=null&&m.filter.length()==0){
    lastCatalog=SystemClock.elapsedRealtime();m.apps=null;m.home();
   }
  }
  JSONArray ds=packet.optJSONArray("dialogs");
  LinkedHashMap<String,JSONObject> next=new LinkedHashMap<>();
  for(int i=0;i<ds.length();i++){
   JSONObject item=ds.optJSONObject(i);String event=item.optString("event");
   put(item,"name",item.optString("source"));
   next.put(event,item);
   if(!dialogs.containsKey(event)&&!m.running&&prefs.getBoolean("popups",true)){
    JSONObject w=watches.get(key(item));
    if(w==null||w.optBoolean("approval",true))emit(item.optBoolean("system")?"系统提示":"需要处理",item,event);
   }
  }
  dialogs.clear();dialogs.putAll(next);deferred.retainAll(next.keySet());
  if(!shown.isEmpty()&&!dialogs.containsKey(shown)){
   if(m.alert!=null){m.alert.setOnDismissListener(null);m.alert.dismiss();m.alert=null;}
   shown="";
  }
  JSONArray states=packet.optJSONArray("states");
  Set<String> seen=new HashSet<>();
  for(int i=0;i<states.length();i++){
   JSONObject state=states.optJSONObject(i),w=watches.get(key(state));
   if(w==null)continue;
   seen.add(key(state));put(w,"miss",0);
   String before=w.optString("state"),now=state.optString("state"),rev=state.optString("revision");
   if("busy".equals(now)){if(!w.has("busyAt"))put(w,"busyAt",System.currentTimeMillis());put(w,"stable",0);}
   if("idle".equals(now)||"done".equals(now)){
    if(w.has("busyAt")){
     int count=rev.equals(w.optString("revision"))?w.optInt("stable")+1:0;
     put(w,"stable",count);
     if(count>=1||now.equals("done")){now="done";w.remove("busyAt");}
     else now="busy";
    }else if(before.equals("done"))now="done";
   }else if("question".equals(now)||"approval".equals(now))w.remove("busyAt");
   put(w,"revision",rev);put(w,"state",now);put(w,"preview",state.optString("preview"));
   boolean alsoDialog=false;
   for(JSONObject item:dialogs.values())if(key(w).equals(key(item)))alsoDialog=true;
   if(!before.equals(now)&&w.optBoolean(now,false)&&!alsoDialog&&(!now.equals("done")||before.equals("busy")))emit(label(now),w,"");
  }
  for(JSONObject w:watches.values())if(!seen.contains(key(w))){
   put(w,"miss",w.optInt("miss")+1);if(w.optInt("miss")>=3){put(w,"state","missing");w.remove("busyAt");}
  }
  if(m.running&&shown.isEmpty()&&!acting&&!m.blocking)for(String event:dialogs.keySet()){
   if(!deferred.contains(event)){showDialog(dialogs.get(event));break;}
  }
  changed();
 }
 void showDialog(JSONObject item){
  if(item==null||!m.running)return;
  shown=item.optString("event");
  m.dialogID="";m.skip="";
  m.popup(item);
 }
 void press(String key){
  if(acting||m.blocking)return;
  acting=true;
  String event=shown;
  m.request(Main.obj("cmd","monitor","press",key,"active",m.id),d->{
   acting=false;
   if(!d.optBoolean("ok"))return;
   deferred.add(event);shown="";
   if(m.alert!=null){m.alert.dismiss();m.alert=null;}
   for(String ref:new ArrayList<>(receipts.keySet()))if(event.equals(receipts.get(ref).optString("event")))mark(ref);
   m.toast("Mac 已接收操作");
   if(d.has("jump")){put(d,"id",d.optString("jump"));jump(d);}
   m.handler.removeCallbacks(timer);m.handler.post(timer);
  });
 }
}
