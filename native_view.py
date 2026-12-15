"""Layout inference for arbitrary macOS AX snapshots. No bundle or version lookup."""
import hashlib
import json
import re
from collections import defaultdict

CHROME={'AXMinimizeButton','AXFullScreenButton','AXCloseButton','AXZoomButton'}
TEXT={'AXStaticText','AXHeading','AXValueIndicator','AXProgressIndicator'}
CHECK={'AXCheckBox','AXSwitch','AXRadioButton'}
FIELDS={'AXTextArea','AXTextField','AXComboBox'}
SCROLL={'AXList','AXTable','AXOutline','AXScrollArea','AXWebArea'}
def digest(obj):
    return hashlib.sha256(json.dumps(obj,sort_keys=True,ensure_ascii=False).encode()).hexdigest()
def bounds(r):
    return [r.get(k,0) for k in ('x','y','w','h')]
def split(snapshot,rows):
    """Prefer actual sidebar containers. Fall back to persistent vertical lanes."""
    w,h=snapshot['width'],snapshot.get('height',0)
    if not w:return 0
    best=(0,0)
    for p in snapshot.get('containers',[]):
        x,y,b,t=bounds(p)
        if x<0 or x>w*.14 or not .08*w<b<=.54*w or x+b>.59*w or t<.40*h:continue
        inside=[r for r in rows if x-3<=r.get('x',-9) and r.get('x',0)+r.get('w',0)<=x+b+4 and r.get('h',0)>4 and (r.get('op') or r.get('canChoose'))]
        if len(inside)<2 or not any(r.get('x',0)>=x+b-2 and r['text'] for r in rows):continue
        score=t/max(h,1)+min(12,len(inside))*.05+.3*(p['role'] in SCROLL)+.5*any(r.get('side') for r in inside)
        best=max(best,(score,x+b))
    if best[0]:return best[1]
    candidates=[r for r in rows if r.get('x',w)<w*.13 and r.get('w',0)<w*.53 and r.get('h',0)>4 and (r.get('side') or r.get('role')=='AXRow')]
    ys=[r.get('y',0) for r in candidates]
    if candidates and (not h or len(set(ys))>=2 and max(ys)-min(ys)>=h*.12):
        return max(r['x']+r['w'] for r in candidates)
    return 0

def spatial_groups(items):
    """Promote dense, aligned siblings to two-dimensional controls in visual order."""
    def cell(r):
        return (r.get('role') in ('AXButton','AXRadioButton','AXToggleButton')
                and r.get('w',0)>10 and r.get('h',0)>10)
    out=[]
    i=0
    while i<len(items):
        first=items[i]
        if not cell(first):
            out.append(first);i+=1;continue
        j=i+1
        while j<len(items) and cell(items[j]) and items[j].get('container')==first.get('container'):
            j+=1
        run=items[i:j]
        lines=[]
        for r in sorted(run,key=lambda c:c['y']+c['h']/2):
            if not lines or abs(r['y']-lines[-1][0]['y'])>min(r['h'],lines[-1][0]['h'])*.3:
                lines.append([])
            lines[-1].append(r)
        for line in lines:line.sort(key=lambda c:c['x'])
        cols=len(lines[0])
        if (2<=cols<=12 and 2<=len(lines) and len(run)>=6
            and all(len(line)==cols and all(abs(a['x']-b['x'])<max(5,b['w']*.15)
                    for a,b in zip(line,lines[0])) for line in lines)):
            out.append(dict(type='matrix',lines=lines,text='',y=lines[0][0]['y']))
        else:
            out.extend(run)
        i=j
    return out

def prepare(snapshot, app=None):
    # app is accepted for compatibility only. Layout is derived on every changed tree.
    rows=snapshot['rows']
    w,h=snapshot['width'],snapshot.get('height',0)
    groups=defaultdict(list)
    for r in rows:
        r['text']=((r.get('value') if r['role']=='AXStaticText' else '') or r.get('label') or r.get('value') or '').strip()
        if r.get('parent'):groups[r['parent']].append(r)
    # Custom buttons and rows often expose a name only through their descendants.
    for r in rows:
        if not r['text'] and r['op'] and r['role'] in ('AXButton','AXLink','AXRow','AXMenuButton','AXGroup'):
            texts=[child['text'] for child in groups[r['key']] if child['role'] in TEXT and child['text']]
            if texts:r['label']=r['text']=' · '.join(dict.fromkeys(texts))[:300]
    zone=0 if snapshot.get('modal') else split(snapshot,rows)
    def left(r):
        x,y,b,t=bounds(r)
        return zone>0 and ((x>=-3 and x+b<=zone+4 and x<zone) or (r.get('side') and (x<zone or not h)))
    def visible(r):
        return ('w' not in r or r['w']>2 and r['h']>2)
    def toolbar(r):
        return r.get('region')=='AXToolbar'
    address=next((r for r in rows if toolbar(r) and r['role']=='AXTextField' and r.get('sub')!='AXSearchField' and r['op']=='edit' and r.get('w',0)>w*.23),None)
    hasWeb=any(c['role']=='AXWebArea' for c in snapshot.get('containers',[]))
    field=next((r for r in reversed(rows) if r['op']=='edit' and r['role']=='AXTextArea' and not left(r) and not toolbar(r) and visible(r) and (not h or (r['y']>.45*h and r['h']<h*.34))),None)
    if field and (not zone and not any(r.get('region')=='AXList' or r.get('role')=='AXRow' or r['text'].lower() in ('发送','发送消息','send') for r in rows)):field=None
    chat=field is not None
    mode='chat' if chat else 'browser' if address and hasWeb else 'form' if zone or any(r['role'] in CHECK|FIELDS|{'AXSlider','AXRow'} for r in rows) else 'document'
    title=snapshot.get('title','')
    if title and snapshot.get('name'):
        for sep in [' — ',' - ',' | ']:
            if title.endswith(sep+snapshot['name']):title=title[:-len(sep+snapshot['name'])]
    nav,tools,tabs,content,tray,jumps,menu,allops=[],[],[],[],[],[],[],[]
    headerKey=None
    if field and not field.get('web') and not address:
        top=next((r for r in rows if r['role']=='AXStaticText' and r.get('x',0)>=zone and 0<=r.get('y',999)<h*.07 and r['text']),None)
        if top:headerKey=top['key'];title=top['text']
    send=None
    seen=set()
    lastSession=None
    quote=None
    table=None
    headings={r['block'] for r in rows if r.get('block') and r['role']=='AXHeading' and r['text']}
    outlines={r.get('block'):r for r in rows if r['role']=='AXRow' and r.get('block')}
    # Associate text and its switch by row, even when the switch title is empty.
    labels={r['block']:r for r in rows if r.get('block') and r['role']=='AXStaticText' and r['text']}
    consumed=set()
    for r in rows:
        lab=labels.get(r.get('block'))
        if lab and r['role'] in CHECK|{'AXSlider'} and r.get('region')=='AXOutline' and (not r['label'] or r['label']==lab['text']):
            r['text']=r['label']=lab['text'];consumed.add(id(lab))
    for r in rows:
        if r.get('canChoose') and left(r) and r['text']:r['op']='point'
    fieldIndex=rows.index(field) if field else -1
    for i,r in enumerate(rows):
        s=r['text'];role=r['role'];x,y,b,t=bounds(r);region=r.get('region','')
        if r.get('sub') in CHROME or id(r) in consumed:continue
        if not s and r['op'] in ('edit','range'):
            r['text']=s='输入框' if r['op']=='edit' else '滑块'
        if not s:continue
        if r['op'] and s:
            allops.append({k:r[k] for k in ('text','role','key','op','value','label','min','max','selected') if k in r})
        if region.startswith('AXMenu') or role.startswith('AXMenuItem'):
            if r['op'] or role=='AXStaticText' and not r.get('parent'):menu.append(r)
            continue
        if r is field or r is address:continue
        if role=='AXHeading' and chat and b<=4 and s.endswith(('：',':')):
            quote=s.lower().startswith(('你','you'));continue
        if role=='AXStaticText' and not r['op'] and (r.get('parent') or r.get('block') in headings):continue
        if role=='AXImage' and r.get('parent'):continue
        if s.startswith(('跳转到用户消息','加载并跳转到第')):jumps.append(r);continue
        if not visible(r) and (not chat or role not in TEXT and region!='AXList'):continue
        if (x,y,s) in seen and t>3:continue
        if t>3:seen.add((x,y,s))
        if role=='AXRadioButton' and (toolbar(r) or r.get('sub')=='AXSegment') or role=='AXTab':
            r['selected']=r.get('selected',False) or str(r.get('value'))=='1'
            tabs.append(r);continue
        if toolbar(r):
            if r['op'] or role in FIELDS:tools.append(r)
            continue
        if left(r):
            if role=='AXHeading' and chat and any(a['text']==s and a['op'] for a in rows):continue
            if role in FIELDS:
                nav.append(r);continue
            if s in ('置顶聊天','取消置顶聊天','归档聊天','取消归档聊天','重命名聊天') and lastSession and abs(lastSession.get('y',-99)-y)<=5:
                lastSession.setdefault('context',[]).append(r);continue
            if s in ('隐藏侧边栏','返回','前进','更多','账号菜单','新版本','用量','打开个人资料菜单','Remote','收起侧栏','收起侧边栏','展开侧边栏','活动视图') or s.startswith(('搜索会话','视图选项','添加工作区','切换模式')):
                tools.append(r);continue
            if role=='AXImage' and lastSession is not None and abs(lastSession.get('y',-99)-y)<18:
                lastSession['meta']=s;continue
            ancestor=outlines.get(r.get('block'))
            if ancestor and ancestor.get('selected'):r['selected']=True
            if role=='AXRow':
                bits=[c['text'] for c in groups[r['key']] if c['text']]
                if bits:r['text']=bits[0];r['meta']=' · '.join(bits[1:])
            if r.get('canChoose'):
                bits=s.splitlines();r['text']=bits[0];r['meta']=' · '.join(bits[1:])[:96]
            if role=='AXRow' or r.get('canChoose') or region=='AXList' and role=='AXButton' or chat and b>zone*.65 and r['op'] and y>h*.2:
                lastSession=r;r['session']=True
            nav.append(r);continue
        if region=='AXToolbar' and role=='AXTextField':continue
        if chat and s.lower() in ('发送消息','发送','send','send message') and r['op'] and y>=field['y']-20:
            send=r;continue
        if role=='AXRadioButton' and (region=='AXTabGroup' or y<h*.15) or region=='AXTabGroup' and r['op']:
            tabs.append(r);continue
        if headerKey and role=='AXStaticText' and y<h*.07 and not region:continue
        if chat and y>=0 and y<h*.055 and t>5 and t<h*.09 and r['op'] and region not in ('AXTable','AXList'):
            tools.append(r);continue
        if chat and role=='AXStaticText' and y>field['y'] and not region:continue
        if chat and (y>=field['y']-4 and i>fieldIndex) and role not in TEXT and region not in ('AXList','AXTable'):
            if r['op']:tray.append(r)
            continue
        if not chat and region=='AXTable' and r.get('block') :
            if not content or content[-1].get('tableID')!=r['block']:
                content.append(dict(tableID=r['block'],cells=[],type='record',text='',x=x,y=y))
            content[-1]['cells'].append(r);continue
        if not chat:
            if role=='AXStaticText' and content and content[-1]['text']==s and abs(content[-1].get('y',0)-y)<=5:continue
            content.append(r);continue
        if role=='AXHeading' and b<=3:continue
        if role=='AXStaticText' and region=='AXTable':
            if not table or x<table['lastX']:
                if not table:
                    table={'type':'table','cells':[],'lastX':0}
                    content.append(table)
                table['cells'].append([])
            if not table['cells']:table['cells'].append([])
            table['cells'][-1].append(s);table['lastX']=x;continue
        table=None
        if role=='AXStaticText' and re.fullmatch(r'(?:\d+月\d+日\s*)?\d{1,2}:\d{2}',s):
            r['type']='time';content.append(r);continue
        if role=='AXStaticText':
            prev=content[-1] if content else {}
            user=quote if quote is not None else x>w*.53 and x+b>w*.72 and b<w*.42
            if prev.get('type')=='prose' and (prev.get('block')==r.get('block') and r.get('block') or abs(y-prev.get('y',-500))<6 and x>=prev.get('end',0)-4 and x-prev.get('end',0)<55):
                prev['text']+=r['value'] or r['label'];prev['end']=x+b;continue
            r.update(type='prose',user=user,end=x+b,bullet=region=='AXList' and bool(r.get('web')))
        elif role=='AXHeading':r['type']='heading'
        elif s in ('复制','复制消息','编辑消息','更多操作','好的回答','有问题的回答','在新对话中分支','点赞','点踩') or s.startswith('用量 '):
            if not content or content[-1].get('type')!='reactions':content.append({'type':'reactions','buttons':[]})
            content[-1]['buttons'].append(r);continue
        elif role=='AXLink' and content and s in content[-1].get('text',''):
            content[-1].setdefault('links',[]).append(r);continue
        content.append(r)
    if not chat:content=spatial_groups(content)
    panes={}
    for c in snapshot.get('containers',[]):
        if c['role'] not in SCROLL or c['h']<h*.26 or c['w']<w*.1:continue
        key='nav' if left(c) else 'main'
        if key not in panes or c['role']=='AXList':panes[key]=c['key']
    if chat:
        focus=next((r['text'] for r in nav if r.get('selected') and r.get('session')),None)
        if focus:title=focus
    snapshot['ui']=dict(conversation=headerKey or "",bodyID=digest(content),navID=digest(nav),mode=mode,title=title,nav=nav,tools=tools,tabs=tabs,items=content,field=field,send=send,tray=tray,jumps=jumps,menu=menu,panes=panes,address=address,controls=allops)
