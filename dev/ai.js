const ai={'com.openai.codex':'ChatGPT · Codex','com.anthropic.claudefordesktop':'Claude','com.deepseek.dsh':'DeepSeek Harness','com.yynxxxxx.codexx':'Codex-X'}
let view='工作台',alertSig='',alertBusy=false
const overlay=el(document.body,'dialog')
function dashboards(parent,apps){
 const cards=el(parent,'section','','cards')
 for(let [key,name] of Object.entries(ai)){
 let a=apps.find(a=>a.id===key);if(!a)continue
 let b=el(cards,'button','','card',()=>run('open',{id:key}))
 el(b,'small',a.running?'● 运行中':'打开应用');el(b,'strong',name)
 }
 el(parent,'h3','全部应用')
}
function workspace(d){
 let tabs=el(main,'nav')
 for(let t of ['工作台','会话','内容','全部控件']){
 el(tabs,'button',t,t===view?'primary':'',()=>{view=t;prev='';screen(d);scrollTo(0,0)})
 }
 let rows=d.rows,actions=rows.filter(r=>r.op==='AXPress'&&r.label)
 let composer=rows.find(r=>r.role==='AXTextArea'&&r.op==='edit')
 let shortcuts=actions.filter(r=>/^(新聊天|新建会话|搜索会话|新对话|开始使用|会话管理|概览|设置|技能和MCP|新建聊天|新建对话|Send|发送|发送消息|停止生成|停止|继续|允许|拒绝|取消|确认|同意|不同意|批准|拒绝一次|运行一次|Allow|Deny|Reject|Approve)$/.test(r.label))
 let texts=rows.filter(r=>r.role==='AXStaticText'&&r.value.trim())
 if(view==='工作台'){
 let quick=el(main,'section')
 for(let r of shortcuts.filter((r,i,a)=>a.findIndex(x=>x.label===r.label)===i)){
 el(quick,'button',r.label,'',()=>run('action',{key:r.key}))
 }
 if(composer){
 let wrap=el(main,'article',''),label=el(wrap,'strong','消息草稿')
 let input=el(wrap,'textarea');input.rows=4;input.placeholder=composer.label||'输入消息';input.value=composer.value==='\n'?'':composer.value
 input.oninput=()=>input.dataset.dirty='1'
 el(wrap,'button','写入桌面输入框','primary',()=>run('action',{key:composer.key,text:input.value}))
 el(wrap,'small','  不自动发送')
 }else el(main,'p',id==='com.anthropic.claudefordesktop'?'请先在 Mac 上完成 Claude 登录或引导。':'当前窗口没有可编辑的消息框，可切换到全部控件。')
 el(main,'h3','窗口内容')
 for(let r of texts.filter(r=>r.value.trim().length>3).slice(-8))el(main,'p',r.value,'bubble')
 return true
 }
 if(view==='内容'){for(let r of texts)el(main,'p',r.value,'bubble');return true}
 if(view==='会话'){
 let list=actions.filter(r=>r.role==='AXRow'||r.role==='AXLink'||(r.role==='AXButton'&&r.label.length>5&&!/归档|置顶|跳转到|删除|关闭|执行缩放|移除|重命名|复制|下载|更新|回退|清空|停止|拒绝|批准|允许/.test(r.label)))
 if(id==='com.yynxxxxx.codexx')list=actions.filter(r=>r.label==='会话管理')
 el(main,'p','桌面应用提供的会话与导航入口')
 for(let r of list)el(main,'button',r.label,'line',()=>run('action',{key:r.key}))
 if(!list.length)el(main,'p','尚未发现可选会话。请在 Mac 展开侧栏。')
 return true
 }
 return false
}
async function watch(alert){
 if(!token||document.hidden||alertBusy)return
 alertBusy=true
 try{
 let d=await api({cmd:'alerts',alert})
 if(!d.source){if(overlay.open)overlay.close();alertSig='';return}
 let sig=JSON.stringify(d)
 if(sig===alertSig)return
 alertSig=sig;overlay.replaceChildren()
 el(overlay,'small','来自 '+d.source);el(overlay,'h2',d.title||'需要你的选择')
 for(let s of d.lines)el(overlay,'p',s)
 let opts=el(overlay,'section')
 for(let r of d.buttons)el(opts,'button',r.title,'primary',()=>watch(r.key))
 el(overlay,'button','稍后处理','line',()=>overlay.close())
 if(!overlay.open)overlay.showModal()
 }catch(e){$('#msg').textContent=e.message;alertSig=''}
 finally{alertBusy=false}
}
setInterval(()=>watch(),1700)
