package local.palmdesk.client;

import android.content.*;
import android.graphics.*;
import android.graphics.drawable.ColorDrawable;
import android.os.*;
import android.text.*;
import android.view.*;
import android.view.inputmethod.*;
import android.widget.*;
import org.json.*;

/** The TextureView is the Android editor. Only committed text crosses the link. */
final class TextTools {
 final Main m;
 final WindowView view;
 final InputMethodManager keyboard;
 String focus="";
 float anchor=.5f,anchorX=.5f;
 boolean keepOverview;
 int serial;
 boolean held,selecting,previewPending;
 long lastPreview;
 PopupWindow menu;
 TextView composition;
 final Runnable hold=()->beginHold();
 TextTools(WindowView window){
  view=window;m=view.host;keyboard=(InputMethodManager)m.getSystemService(Context.INPUT_METHOD_SERVICE);
  view.setFocusableInTouchMode(true);
 }
 boolean active(){return !focus.isEmpty()&&view==m.live&&m.running&&view.ready;}
 void cancel(){
  serial++;previewPending=false;view.removeCallbacks(hold);held=selecting=false;
  if(menu!=null){menu.dismiss();menu=null;}
 }
 void close(){
  cancel();
  if(!focus.isEmpty()){
   focus="";keyboard.hideSoftInputFromWindow(view.getWindowToken(),0);view.clearFocus();
  }
  compose("");
 }
 void compose(String s){
  if(composition==null&&!s.isEmpty()){
   composition=m.txt("",15,Main.INK,true);composition.setSingleLine(true);m.pad(composition,12,6);
   m.foot.addView(composition,0,new LinearLayout.LayoutParams(-1,-2));
  }
  if(composition!=null){composition.setText(s);composition.setVisibility(s.isEmpty()?View.GONE:View.VISIBLE);}
 }
 void keyboard(){
  if(active()&&view.keyboardOpen()){close();return;}
  int turn=++serial;
  m.enqueue(Main.obj("kind","keyboard"),r->{
   if(turn!=serial||view!=m.live)return;
   if(r.has("error")){m.toast(r.optString("error"));return;}
   show(r);
  });
 }
 void show(JSONObject result){
  if(!m.running||m.live!=view||!view.ready||result.optString("focus").isEmpty())return;
  keepOverview=false;anchorX=(float)result.optDouble("anchorX",.5);
  anchor=(float)result.optDouble("anchorY",.5);focus=result.optString("focus");compose("");
  view.requestFocus();if(view.keyboardOpen())view.layoutImage();
  keyboard.restartInput(view);
  view.post(()->{if(active())keyboard.showSoftInput(view,InputMethodManager.SHOW_IMPLICIT);});
 }
 void tap(JSONObject target){
  int turn=++serial;
  Monitor.put(target,"detectEditor",true);
  m.enqueue(target,r->{
   if(turn!=serial||view!=m.live)return;
   if(r.has("error")){close();m.toast(r.optString("error"));return;}
   if(r.optBoolean("editable"))show(r);else close();
  });
 }
 void down(){
  cancel();
  if(view.downStamp!=null&&!view.drag)view.postDelayed(hold,ViewConfiguration.getLongPressTimeout());
 }
 void beginHold(){
  if(view!=m.live||!view.ready||view.multi||view.scrolling||!view.stamp.equals(view.downStamp))return;
  held=true;view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
 }
 boolean gesture(MotionEvent e,float x,float y){
  int a=e.getActionMasked();
  boolean moved=Math.hypot(x-view.downX,y-view.downY)>=m.dp(7);
  if(!held&&!moved&&e.getEventTime()-view.since>=ViewConfiguration.getLongPressTimeout()&&!view.drag)beginHold();
  if(moved||a==MotionEvent.ACTION_UP)view.removeCallbacks(hold);
  if(!held)return false;
  selecting|=moved;
  if(a!=MotionEvent.ACTION_UP&&a!=MotionEvent.ACTION_MOVE)return true;
  boolean finish=a==MotionEvent.ACTION_UP;
  if(!finish&&(!selecting||previewPending||e.getEventTime()-lastPreview<90))return true;
  final boolean range=selecting;
  final int turn=serial;
  JSONObject origin=view.point(view.downX,view.downY);
  JSONObject q=view.point(view.downX,view.downY);
  Monitor.put(q,"kind",range?"selectText":"context");
  if(range){Monitor.put(q,"end",view.point(x,y));Monitor.put(q,"preview",!finish);}
  if(!finish){lastPreview=e.getEventTime();previewPending=true;}
  else held=selecting=false;
  m.enqueue(q,r->{
   if(!finish){previewPending=false;return;}
   if(turn!=serial||view!=m.live||!view.ready||!m.running)return;
   if(r.has("error")){m.toast(r.optString("error"));return;}
   if(active())focus=r.optString("focus",focus);
   popup(x,y,origin,r);
  });
  return true;
 }
 void popup(float x,float y,JSONObject origin,JSONObject result){
  LinearLayout row=m.box(true);m.pad(row,4,3);m.paint(row,0xff1c2423,17);
  PopupWindow pop=new PopupWindow(row,-2,-2,false);menu=pop;
  pop.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));pop.setOutsideTouchable(true);pop.setElevation(m.dp(8));
  String[][] actions={{"复制","copy"},{"粘贴","paste"},{"全选","selectAll"},{"右键","right"}};
  for(String[] act:actions){
   Button b=m.pill(act[0],0,Color.WHITE,v->{
    pop.dismiss();
    if(act[1].equals("right")){Monitor.put(origin,"kind","right");m.touch(origin);return;}
    if(act[1].equals("paste")&&result.optString("focus").isEmpty()){
     m.toast("请先长按可编辑的输入框");return;
    }
    m.remoteKey(act[1],result.optString("focus"));
   });
   m.pad(b,4,4);m.add(row,b,m.dp(62),m.dp(43),0,0);
  }
  int[] pos=new int[2];view.getLocationInWindow(pos);
  int left=Math.max(m.dp(5),Math.min(m.base.getWidth()-m.dp(262),pos[0]+(int)x-m.dp(125)));
  int top=pos[1]+(int)y;
  top=top<pos[1]+m.dp(76)?top+m.dp(16):top-m.dp(68);
  pop.showAtLocation(view,Gravity.TOP|Gravity.LEFT,left,top);
 }
 void send(String key,String kind,String text){
  if(!active()||!key.equals(focus))return;
  JSONObject q=Main.obj("kind",kind,"focus",key,"text",text);
  m.enqueue(q,r->{
   if(key.equals(focus)&&r.has("error")){close();m.toast(r.optString("error"));}
  });
 }
 InputConnection connect(EditorInfo out){
  if(!active())return null;
  out.inputType=InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS;
  out.imeOptions=EditorInfo.IME_FLAG_NO_FULLSCREEN|EditorInfo.IME_FLAG_NO_EXTRACT_UI|EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING|EditorInfo.IME_ACTION_NONE;
  out.initialSelStart=out.initialSelEnd=0;
  return new RemoteConnection(focus);
 }
 final class RemoteConnection extends BaseInputConnection {
  final String key;
  String draft="";
  RemoteConnection(String k){super(view,true);key=k;}
  boolean valid(){return active()&&key.equals(focus);}
  void stage(String s){
   draft=s;Editable e=getEditable();e.replace(0,e.length(),s);Selection.setSelection(e,e.length());compose(s);
  }
  @Override public boolean setComposingText(CharSequence t,int cursor){
   if(!valid())return false;
   stage(t.toString());return true;
  }
  @Override public boolean finishComposingText(){
   if(valid()&&!draft.isEmpty())commitText(draft,1);
   return true;
  }
  @Override public boolean commitText(CharSequence t,int cursor){
   if(!valid())return false;
   String s=t.toString();stage("");
   if(s.isEmpty())return true;
   if(s.equals("\n")||s.equals("\r"))send(key,"enter","");
   else if(s.length()>1500||s.contains("\n")||s.contains("\t")||s.contains("\r"))send(key,"paste",s);
   else send(key,"type",s);
   return true;
  }
  @Override public boolean deleteSurroundingText(int before,int after){
   if(!valid())return false;
   int n=Math.min(32,Math.max(0,before));
   while(n-->0){
    if(!draft.isEmpty())stage(draft.substring(0,draft.offsetByCodePoints(draft.length(),-1)));
    else send(key,"delete","");
   }
   return true;
  }
  @Override public boolean deleteSurroundingTextInCodePoints(int a,int b){return deleteSurroundingText(a,b);}
  @Override public boolean performEditorAction(int action){
   if(action==EditorInfo.IME_ACTION_DONE){finishComposingText();close();return true;}
   return false;
  }
  @Override public boolean sendKeyEvent(KeyEvent e){
   if(!valid())return false;
   if(e.getAction()==KeyEvent.ACTION_UP)return true;
   if(e.getAction()==KeyEvent.ACTION_MULTIPLE&&e.getCharacters()!=null)return commitText(e.getCharacters(),1);
   if(e.getKeyCode()==KeyEvent.KEYCODE_DEL)return deleteSurroundingText(1,0);
   if(e.getKeyCode()==KeyEvent.KEYCODE_ENTER){if(draft.isEmpty())send(key,"enter","");else finishComposingText();return true;}
   int c=e.getUnicodeChar();
   if(c>=32&&Character.isValidCodePoint(c))return commitText(new String(Character.toChars(c)),1);
   return false;
  }
  @Override public boolean performContextMenuAction(int action){
   if(!valid())return false;
   if(action==android.R.id.paste)m.remoteKey("paste",key);
   else if(action==android.R.id.copy)m.remoteKey("copy",key);
   else if(action==android.R.id.selectAll)m.remoteKey("selectAll",key);
   else return false;
   return true;
  }
 }
}
