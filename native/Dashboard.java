package local.palmdesk.client;

import android.app.*;
import android.view.*;
import android.widget.*;
import android.graphics.*;
import android.graphics.drawable.*;
import android.content.res.ColorStateList;
import java.util.*;
import org.json.*;

final class Dashboard {
 static final int INK=0xff18221f,PAPER=0xfff7f8f4,QUIET=0xff66726d;
 final Main m;
 final Monitor mon;
 TextView headline,caption,signal,bellCount;
 LinearLayout hero;
 Dashboard(Main host){m=host;mon=m.monitor;}
 void update(){
  int count=mon.dialogs.size()+mon.receipts.size();
  if(bellCount!=null){bellCount.setVisibility(count>0?View.VISIBLE:View.GONE);bellCount.setText(String.valueOf(count));}
  if(hero==null||!m.id.isEmpty())return;
  JSONObject w=mon.primary();
  String state=w==null?"":w.optString("state");
  boolean wait=state.equals("question")||state.equals("approval")||!mon.dialogs.isEmpty();
  String top=mon.offline?"暂时失去连接":!mon.dialogs.isEmpty()?mon.dialogs.values().iterator().next().optString("source")+" · 有新提示":
    w==null?"关注窗口":w.optString("name")+"  ·  "+Monitor.label(state);
  headline.setText(top);
  caption.setText(mon.watches.isEmpty()&&mon.dialogs.isEmpty()?"在应用内轻点铃铛，选择何时提醒你":
   mon.watches.size()+" 个关注窗口   /   "+mon.dialogs.size()+" 个弹窗   /   "+mon.receipts.size()+" 条未读回执");
  if(w!=null&&state.equals("busy")&&!wait){
   long elapsed=Math.max(0,System.currentTimeMillis()-w.optLong("busyAt"))/1000;
   signal.setText(String.format(Locale.ROOT,"%02d:%02d   ›",elapsed/60,elapsed%60));
  }else signal.setText(wait?"待处理  ›":mon.serving?"后台提醒已开启  ›":"提醒设置  ›");
  GradientDrawable g=new GradientDrawable(GradientDrawable.Orientation.TL_BR,wait?new int[]{0xff191712,0xff453421,0xff976229}:new int[]{0xff101714,0xff133b34,0xff238779});
  g.setCornerRadius(m.dp(24));hero.setBackground(g);
 }
 void header(){
  FrameLayout box=new FrameLayout(m);
  ImageButton b=new ImageButton(m);b.setImageResource(WatchService.bell(m));b.setColorFilter(INK);
  b.setContentDescription(m.id.isEmpty()?"提醒与回执":"什么时候提醒我");
  b.setOnClickListener(v->settings());m.round(b,0xffeef1ec,20,0);box.addView(b,m.dp(42),m.dp(42));
  bellCount=m.txt("",10,Color.WHITE,true);bellCount.setGravity(Gravity.CENTER);m.paint(bellCount,0xffcf653c,10);
  box.addView(bellCount,new FrameLayout.LayoutParams(m.dp(17),m.dp(17),Gravity.RIGHT|Gravity.TOP));
  m.add(m.bar,box,m.dp(44),m.dp(44),0,6);update();
 }
 void summary(){
  hero=new LinearLayout(m){
   final Paint glow=new Paint(Paint.ANTI_ALIAS_FLAG);
   final Path wave=new Path();
   @Override protected void dispatchDraw(Canvas c){
    float w=getWidth(),h=getHeight();
    c.save();c.clipRect(w*.38f,0,w-h*.25f,h);
    glow.setStyle(Paint.Style.STROKE);glow.setStrokeWidth(Math.max(1f,h/110));
    for(int i=0;i<27;i++){
     float t=i/26f;
     glow.setColor(Color.argb((int)(36*Math.sin(Math.PI*t)),220,255,232));
     wave.reset();wave.moveTo(.38f*w,h*(1.1f+t*.5f));
     wave.cubicTo(.60f*w,-h*t,.67f*w,h*(1.4f-t),.79f*w,h*.4f);
     wave.quadTo(.84f*w,h*t,.94f*w,-h*.3f);
     c.drawPath(wave,glow);
    }
    c.restore();super.dispatchDraw(c);
   }
  };hero.setGravity(Gravity.CENTER_VERTICAL);m.pad(hero,20,16);
  LinearLayout words=m.box(false);
  headline=m.txt("",20,Color.WHITE,true);m.cut(headline,1);words.addView(headline);
  caption=m.txt("",12,0xffc3dfd6,false);caption.setPadding(0,m.dp(7),0,0);words.addView(caption);
  m.add(hero,words,0,-2,1,4);
  signal=m.txt("",12,Color.WHITE,true);m.paint(signal,0x26ffffff,18);m.pad(signal,11,8);hero.addView(signal);
  hero.setOnClickListener(v->settings());m.add(m.content,hero,-1,-2,0,8);update();
 }
 void running(){
  ArrayList<JSONObject> open=new ArrayList<>();
  for(int i=0;i<m.apps.length();i++){JSONObject a=m.apps.optJSONObject(i);if(a.optBoolean("running"))open.add(a);}
  LinearLayout top=m.box(true);
  TextView title=m.txt("正在运行",18,INK,true);m.pad(title,6,10);top.addView(title);
  TextView count=m.txt(""+open.size(),12,QUIET,true);m.paint(count,0xffe8ebe6,13);m.pad(count,9,4);top.addView(count);
  m.add(top,new View(m),0,1,1,0);
  Button reload=m.pill("刷新",0,QUIET,v->{if(!m.blocking){mon.catalog="";m.apps=null;m.home();}});m.pad(reload,9,3);
  m.add(top,reload,-2,m.dp(42),0,0);m.appList.addView(top);
  HorizontalScrollView list=new HorizontalScrollView(m);list.setHorizontalScrollBarEnabled(false);
  LinearLayout items=m.box(true);
  for(JSONObject a:open){
   String key=a.optString("id"),name=a.optString("name");
   LinearLayout card=m.box(true);m.pad(card,12,9);card.setContentDescription("正在运行 · "+name);
   card.setOnClickListener(v->{m.hideKeyboard();m.open(key,name);});card.setOnLongClickListener(v->m.appMenu(key,name));m.round(card,Color.WHITE,18,0xffe6e9e4);
   m.add(card,m.icon(key,36),m.dp(36),m.dp(36),0,9);
   LinearLayout words=m.box(false);
   TextView label=m.txt(name,14,INK,true);m.cut(label,1);words.addView(label);
   TextView hint=m.txt("●  运行中",11,0xff168469,false);hint.setPadding(0,m.dp(4),0,0);words.addView(hint);
   m.add(card,words,0,-2,1,0);m.add(items,card,m.dp(154),m.dp(66),0,9);
  }
  if(open.isEmpty())items.addView(m.txt("暂无运行中的应用",14,QUIET,false));
  list.addView(items);m.add(m.appList,list,-1,-2,0,8);
 }
 interface Change{void set(boolean value);}
 void toggle(LinearLayout group,String label,boolean value,Change change){
  Switch s=new Switch(m);s.setText(label);s.setTextColor(INK);s.setTextSize(16);s.setChecked(value);
  s.setSwitchPadding(m.dp(18));m.pad(s,16,13);
  int[][] states={{android.R.attr.state_checked},{}};
  s.setThumbTintList(ColorStateList.valueOf(Color.WHITE));
  s.setTrackTintList(new ColorStateList(states,new int[]{INK,0xffc1c6c2}));
  s.setOnCheckedChangeListener((v,b)->change.set(b));group.addView(s,-1,-2);
 }
 LinearLayout group(LinearLayout l,String title){
  TextView h=m.txt(title,17,INK,true);m.pad(h,8,12);l.addView(h);
  LinearLayout g=m.box(false);m.round(g,0xfff0f2ee,19,0);m.add(l,g,-1,-2,0,6);return g;
 }
 void options(JSONObject w){
  LinearLayout l=m.panel("什么时候提醒我");
  LinearLayout g=group(l,w.optString("name")+"  ·  窗口 "+w.optInt("window"));
  for(String type:new String[]{"done","approval","question"}){
   toggle(g,Monitor.label(type),w.optBoolean(type,true),on->{Monitor.put(w,type,on);if(mon.watches.containsKey(Monitor.key(w)))mon.save();});
  }
  String key=Monitor.key(w);boolean watching=mon.watches.containsKey(key);
  Button save=m.button(watching?"取消关注":"关注这个窗口",true,v->{
   if(watching)mon.watches.remove(key);
   else{
    if(mon.watches.size()>=4){m.toast("最多同时关注 4 个窗口");return;}
    mon.watches.put(key,w);
   }
   mon.save();m.dismiss();m.toast(watching?"已取消关注":"已关注 "+w.optString("name"));
   if(!watching&&mon.prefs.getBoolean("background",true))mon.background(true);
  });
  m.add(l,save,-1,m.dp(52),0,10);
  l.addView(m.listAction("全部关注与回执   ›",v->center()));
  m.showPanel(l);
 }
 void settings(){
  if(m.live!=null&&!m.isDesktop()&&m.latest!=null&&m.latest.optInt("window")>0){
   JSONObject w=Main.obj("id",m.id,"name",m.name,"pid",m.latest.optInt("pid"),"window",m.latest.optInt("window"),
    "done",true,"approval",true,"question",true);
   options(mon.watches.getOrDefault(Monitor.key(w),w));return;
  }
  center();
 }
 void center(){
  LinearLayout l=m.panel("关注与回执");
  if(!mon.enabled)l.addView(m.txt("请连接 0.13 或更高版本的 Mac 服务",14,QUIET,false));
  LinearLayout live=group(l,"关注窗口");
  if(mon.watches.isEmpty()){
   TextView hint=m.txt("打开一个应用，轻点顶部铃铛，选择什么时候提醒你。",14,QUIET,false);m.pad(hint,16,14);live.addView(hint);
  }
  for(JSONObject w:mon.watches.values()){
   LinearLayout row=m.box(true);
   m.add(row,m.listAction(w.optString("name")+"  ·  "+Monitor.label(w.optString("state")),v->{m.dismiss();mon.jump(w);}),0,-2,1,0);
   row.addView(m.listAction("设置",v->options(w)));live.addView(row);
  }
  if(!mon.dialogs.isEmpty()){
   LinearLayout pending=group(l,"待处理弹窗");
   for(String event:mon.dialogs.keySet()){
    JSONObject d=mon.dialogs.get(event);
    pending.addView(m.listAction(d.optString("source")+"  ·  查看提示   ›\n"+Monitor.original(d),v->mon.reveal(event)));
   }
  }
  if(!mon.receipts.isEmpty()){
   LinearLayout events=group(l,"未读回执");
   ArrayList<String> keys=new ArrayList<>(mon.receipts.keySet());Collections.reverse(keys);
   for(String ref:keys){
    JSONObject receipt=mon.receipts.get(ref);
    Button entry=m.listAction(receipt.optString("headline")+"   ›\n"+receipt.optString("body"),v->{m.dismiss();mon.handle(ref);});
    entry.setOnLongClickListener(v->{
     TextView detail=m.label(receipt.optString("body"),16,INK,false);detail.setTextIsSelectable(true);m.pad(detail,20,16);
     ScrollView scroll=new ScrollView(m);scroll.addView(detail);
     new AlertDialog.Builder(m).setTitle(receipt.optString("headline")).setView(scroll)
      .setPositiveButton("前往窗口",(d,i)->{m.dismiss();mon.handle(ref);}).setNegativeButton("返回",null).show();
     return true;
    });events.addView(entry);
   }
   events.addView(m.listAction("全部标为已阅",v->{for(String ref:keys)mon.mark(ref);center();}));
  }
  LinearLayout settings=group(l,"安卓通知");
  toggle(settings,"后台显示关注窗口",mon.serving,on->mon.background(on));
  toggle(settings,"系统与应用弹窗提醒",mon.prefs.getBoolean("popups",true),on->mon.prefs.edit().putBoolean("popups",on).apply());
  toggle(settings,"强提醒 · 响铃与振动",mon.prefs.getBoolean("strong",true),on->mon.prefs.edit().putBoolean("strong",on).apply());
  l.addView(m.listAction("通知权限与振动设置   ›",v->mon.settings()));
  m.showPanel(l);
 }
}
