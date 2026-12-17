package local.palmdesk.client;

import android.app.*;
import android.content.*;
import android.os.*;
import android.graphics.Color;

public final class WatchService extends Service {
 static final String QUIET="watch.live",LOUD="watch.urgent",NORMAL="watch.silent";
 static final int LIVE=410;
 static Monitor owner;
 static int bell(Context c){return c.getResources().getIdentifier("bell","drawable",c.getPackageName());}
 static void channels(Context c){
  NotificationManager m=c.getSystemService(NotificationManager.class);
  NotificationChannel ongoing=new NotificationChannel(QUIET,"关注窗口 · 实时状态",NotificationManager.IMPORTANCE_LOW);
  ongoing.setSound(null,null);ongoing.enableVibration(false);ongoing.setShowBadge(false);
  NotificationChannel urgent=new NotificationChannel(LOUD,"任务与弹窗 · 强提醒",NotificationManager.IMPORTANCE_HIGH);
  urgent.setVibrationPattern(new long[]{0,240,110,360,150,320});urgent.enableVibration(true);
  urgent.enableLights(true);urgent.setLightColor(0xff23d9ac);
  NotificationChannel normal=new NotificationChannel(NORMAL,"任务与弹窗 · 静音",NotificationManager.IMPORTANCE_LOW);
  normal.setSound(null,null);normal.enableVibration(false);
  for(NotificationChannel n:new NotificationChannel[]{ongoing,urgent,normal})m.createNotificationChannel(n);
 }
 static Notification status(Context c){
  if(owner!=null)return owner.status();
  return new Notification.Builder(c,QUIET).setSmallIcon(bell(c)).setContentTitle("掌桌 · 正在连接").setOngoing(true).build();
 }
 @Override public int onStartCommand(Intent intent,int flags,int startId){
  channels(this);
  if(owner==null){stopSelf();return START_NOT_STICKY;}
  startForeground(LIVE,status(this));
  if(intent!=null&&"read".equals(intent.getAction()))owner.mark(intent.getStringExtra("receipt"));
  if(intent!=null&&"stop".equals(intent.getAction()))owner.background(false);
  return START_NOT_STICKY;
 }
 @Override public IBinder onBind(Intent i){return null;}
 @Override public void onDestroy(){stopForeground(STOP_FOREGROUND_REMOVE);super.onDestroy();}
}
