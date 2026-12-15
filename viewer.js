let live=false, generation=0, pageFrame=null, pollTimer, noticeTimer, zoom=1,tx=0,ty=0
const viewer=el(document.body,'div');viewer.id='viewer';viewer.hidden=true
viewer.innerHTML='<div id="stage"><canvas id="surface"></canvas><div id="notice" hidden></div></div><div id="write" hidden><input maxlength="1500" placeholder="先点桌面输入框，再在这里打字" autocomplete="off"><button id="erase">退格</button><button id="insert" class="on">写入</button></div><div id="tools"><button id="returnHome">‹ 应用</button><strong></strong><button id="cycle" hidden>换窗</button><button id="turn">横看</button><button id="full">全屏</button><button id="fit">适配</button><button id="keypad">键盘</button><button id="drag">拖动</button><button id="more">更多</button><button id="controls" hidden>控件版</button><button id="dbl" hidden>双击</button><button id="guide" hidden>手势</button></div>'
const stage=$('#stage'),canvas=$('#surface'),ctx=canvas.getContext('2d',{alpha:false}),draft=$('#write input')
let dragMode=false,doubleMode=false,more=false,frameDelay=60,inputQueue=Promise.resolve()
function notice(s,t=2600){
 clearTimeout(noticeTimer);$('#notice').textContent=s;$('#notice').hidden=!s
 if(t)noticeTimer=setTimeout(()=>$('#notice').hidden=true,t)
}
const clamp=(n,l,h)=>Math.min(h,Math.max(l,n))
function layout(){
 if(!pageFrame)return
 const W=stage.clientWidth,H=stage.clientHeight
 const f=Math.min(W/pageFrame.width,H/pageFrame.height)*zoom
 const w=pageFrame.width*f,h=pageFrame.height*f
 tx=clamp(tx,-Math.max(0,(w-W)/2),Math.max(0,(w-W)/2))
 ty=clamp(ty,-Math.max(0,(h-H)/2),Math.max(0,(h-H)/2))
 Object.assign(canvas.style,{width:w+'px',height:h+'px',left:((W-w)/2+tx)+'px',top:((H-h)/2+ty)+'px'})
 $('#fit').textContent=zoom>1.01?'适配':'+ 放大'
}
function fit(){zoom=1;tx=ty=0;layout()}
new ResizeObserver(layout).observe(stage)
function unturn(){viewer.classList.remove('turned');$('#turn').textContent='横看';fit()}
$('#turn').onclick=()=>{
 if(viewer.classList.contains('turned'))return unturn()
 viewer.style.setProperty('--vh',innerHeight+'px');viewer.classList.add('turned');$('#turn').textContent='竖看';fit()
}
window.addEventListener('orientationchange',unturn)
window.addEventListener('resize',()=>{ viewer.style.setProperty('--vh',innerHeight+'px');if(innerWidth>innerHeight&&viewer.classList.contains('turned'))unturn()})
function stopView(){
 unturn();live=false;generation++;clearTimeout(pollTimer);pageFrame=null;viewer.hidden=true
 document.documentElement.classList.remove('live');draft.value='';draft.blur()
 ctx.clearRect(0,0,canvas.width,canvas.height);canvas.hidden=true
 if(document.fullscreenElement)document.exitFullscreen().catch(()=>{})
}
function startView(name){
 live=true;document.documentElement.classList.add('live');viewer.hidden=false
 $('#tools strong').textContent=name;canvas.hidden=true;$('#cycle').hidden=true
 $('#write').hidden=true;$('#keypad').classList.remove('on')
 dragMode=doubleMode=false;$('#drag').classList.remove('on');$('#dbl').classList.remove('on')
 more=false;toggleMore();pageFrame=null;fit()
 notice('正在连接 '+name,0);frameDelay=60;nextFrame(++generation)
}
async function nextFrame(g){
 if(g!==generation||!live)return
 let delay=frameDelay
 if(!document.hidden){
 try{
 let d=await api({cmd:'frame',id,pixels:Math.ceil(Math.max(stage.clientWidth,stage.clientHeight)*devicePixelRatio),known:pageFrame?.seq})
 if(!live||g!==generation)return
 if(d.jpeg){
 const img=new Image();img.src='data:image/jpeg;base64,'+d.jpeg;await img.decode()
 if(!live||g!==generation)return
 if(!pageFrame||pageFrame.width!==d.width||pageFrame.height!==d.height)fit()
 if(canvas.width!==img.width||canvas.height!==img.height){canvas.width=img.width;canvas.height=img.height}
 ctx.drawImage(img,0,0);canvas.hidden=false
 if(!pageFrame)notice('单指滑动滚屏 · 双指缩放与平移 · 长按右键')
 frameDelay=40
 }else frameDelay=Math.min(320,frameDelay+35)
 pageFrame={width:d.width,height:d.height,stamp:d.stamp,seq:d.seq}
 $('#cycle').hidden=d.count<2
 layout();delay=frameDelay
 }catch(e){if(live&&g===generation){notice(e.message,0);canvas.hidden=true;pageFrame=null;delay=900}}
 }else delay=550
 if(live&&g===generation)pollTimer=setTimeout(()=>nextFrame(g),delay)
}
function sendTouch(kind,args={}){
 if(!pageFrame||!live)return Promise.resolve(false)
 const g=generation,stamp=pageFrame.stamp
 frameDelay=25
 return inputQueue=inputQueue.then(async()=>{
 if(!live||g!==generation||overlay.open)return false
 try{await api({cmd:'touch',id,stamp,kind,...args});return true}
 catch(e){notice(e.message);return false}
 })
}
$('#returnHome').onclick=()=>{stopView();run('apps')}
$('#controls').onclick=()=>{stopView();run('refresh')}
$('#cycle').onclick=()=>api({cmd:'cycle',id}).catch(e=>notice(e.message))
$('#full').onclick=async()=>{try{if(document.fullscreenElement)await document.exitFullscreen();else await document.documentElement.requestFullscreen()}catch(e){notice('此浏览器暂不支持全屏')}}
document.addEventListener('fullscreenchange',()=>{$('#full').textContent=document.fullscreenElement?'退出全屏':'全屏';fit()})
$('#fit').onclick=()=>{if(zoom>1.01)fit();else{zoom=1.8;layout()}}
$('#keypad').onclick=()=>{$('#write').hidden=!$('#write').hidden;$('#keypad').classList.toggle('on',!$('#write').hidden);if(!$('#write').hidden)draft.focus();else draft.blur()}
$('#erase').onclick=()=>{if(draft.value)draft.value=Array.from(draft.value).slice(0,-1).join('');else sendTouch('delete')}
$('#insert').onclick=async()=>{let text=draft.value;if(text&&await sendTouch('type',{text})&&text===draft.value)draft.value=''}
$('#drag').onclick=()=>{dragMode=!dragMode;$('#drag').classList.toggle('on',dragMode);notice(dragMode?'单指拖动桌面对象，松手后执行':'单指滑动滚屏')}
$('#dbl').onclick=()=>{doubleMode=!doubleMode;$('#dbl').classList.toggle('on',doubleMode);notice(doubleMode?'下一次轻触将双击':'轻触单击')}
function toggleMore(){for(let k of ['controls','dbl','guide'])$('#'+k).hidden=!more;$('#more').textContent=more?'收起':'更多'}
$('#more').onclick=()=>{more=!more;toggleMore();$('#tools').scrollLeft=more?$('#tools').scrollWidth:0}
$('#guide').onclick=()=>notice('轻触点击，长按右键，单指滚动。双指缩放、平移。点桌面输入框后选键盘。',6000)
const fingers=new Map()
let gesture=null
function normal(p){
 const b=canvas.getBoundingClientRect()
 const x=(p.x-b.left)/b.width,y=(p.y-b.top)/b.height;return viewer.classList.contains('turned')?{x:y,y:1-x}:{x,y}
}
function inside(p){return p.x>=0&&p.x<1&&p.y>=0&&p.y<1}
function pair(){
 const [a,b]=[...fingers.values()],r=stage.getBoundingClientRect()
 const x=(a.x+b.x-r.left*2-r.width)/2,y=(a.y+b.y-r.top*2-r.height)/2,d=Math.max(5,Math.hypot(a.x-b.x,a.y-b.y))
 return viewer.classList.contains('turned')?{x:y,y:-x,d}:{x,y,d}
}
stage.oncontextmenu=e=>e.preventDefault()
stage.onpointerdown=e=>{
 e.preventDefault()
 if(!pageFrame)return
 stage.setPointerCapture(e.pointerId)
 const p={x:e.clientX,y:e.clientY}
 fingers.set(e.pointerId,p)
 if(fingers.size===1)gesture={p,stamp:pageFrame.stamp,n:normal(p),time:Date.now(),path:[],right:e.button===2}
 else gesture={pair:pair(),zoom,tx,ty}
}
stage.onpointermove=e=>{
 if(!fingers.has(e.pointerId)||!gesture)return
 const p={x:e.clientX,y:e.clientY};fingers.set(e.pointerId,p)
 if(gesture.pair){
 if(fingers.size!==2)return
 const m=pair(),old=gesture.pair;zoom=clamp(gesture.zoom*m.d/old.d,1,5)
 tx=m.x-(old.x-gesture.tx)*zoom/gesture.zoom;ty=m.y-(old.y-gesture.ty)*zoom/gesture.zoom;layout()
 }else{
 const n=normal(p);if(inside(n))gesture.path.push(n)
 }
}
stage.onpointercancel=()=>{fingers.clear();gesture=null}
stage.onpointerup=e=>{
 const g=gesture;fingers.delete(e.pointerId)
 if(!fingers.size)gesture=null
 if(!g||g.pair||!inside(g.n)||pageFrame?.stamp!==g.stamp)return
 const end=normal({x:e.clientX,y:e.clientY})
 if(Math.hypot(e.clientX-g.p.x,e.clientY-g.p.y)<8){
 if(!inside(end))return
 sendTouch(g.right||Date.now()-g.time>530?'right':doubleMode?'double':'tap',g.n)
 doubleMode=false;$('#dbl').classList.remove('on')
 }else if(dragMode){
 if(inside(end))g.path.push(end)
 sendTouch('drag',{...g.n,path:g.path.filter((_,i,a)=>i%Math.ceil(a.length/42)===0||i===a.length-1)})
 }else sendTouch('scroll',{...g.n,dx:Math.round((end.x-g.n.x)*pageFrame.width),dy:Math.round((end.y-g.n.y)*pageFrame.height)})
}
stage.onwheel=e=>{e.preventDefault();const p=normal({x:e.clientX,y:e.clientY});if(inside(p))sendTouch('scroll',{...p,dx:-Math.round(e.deltaX),dy:-Math.round(e.deltaY)})}
