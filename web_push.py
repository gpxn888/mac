"""Only the paired iPhone can opt in. Keys and subscriptions never go to Pages."""
import json
import os
import subprocess as sp
import tempfile
import threading


def invoke(args, row=None):
    result=sp.run(['./palm-webpush',*args],input=json.dumps(row),text=True,
                  stdout=sp.PIPE,stderr=sp.DEVNULL,timeout=11,check=True)
    return json.loads(result.stdout)


class WebAlerts:
    def __init__(self, state, pair):
        self.path=state/'web-alert.json'
        self.pair=pair
        self.lock=threading.Lock()

    def read(self):
        try:
            row=json.loads(self.path.read_text())
            if row.get('owner') and row['owner']==self.pair.active_digest():
                return row
        except (ValueError,OSError,AttributeError):
            pass
        return {}

    def write(self,row):
        with tempfile.NamedTemporaryFile(mode='w',dir=self.path.parent,delete=False) as f:
            json.dump(row,f)
        os.replace(f.name,self.path)

    def configure(self,q):
        with self.lock:
            if not self.pair.valid(q.get('grant')):
                return {'error':'请重新扫码配对'}
            try:
                return self._configure(q)
            except (OSError,ValueError,KeyError,TypeError,sp.SubprocessError):
                return {'error':'无法登记，请检查 Mac 网页推送组件及回执'}

    def _configure(self,q):
        action=q.get('action')
        row=self.read()
        if not row:
            row=invoke(['init'])
            row['owner']=self.pair.active_digest()
            self.write(row)
        message=''
        if action=='remove':
            row.pop('subscription',None)
            self.write(row)
        elif action=='enabled':
            if not row.get('subscription'):return {'error':'请先绑定'}
            row['enabled']=q.get('enabled') is True
            self.write(row)
        elif action=='popups':
            if not row.get('subscription'):return {'error':'请先绑定'}
            row['popups']=q.get('popups') is True
            self.write(row)
        elif action in ('test','bind'):
            if action=='bind':
                raw=q.get('data','')
                if not isinstance(raw,str) or len(raw)>4096:return {'error':'回执无效'}
                data=json.loads(raw)
                if not isinstance(data,dict) or data.get('key')!=row['public']:
                    return {'error':'回执与本机不匹配，请重新复制绑定码'}
                row['subscription']=data['subscription']
                row['enabled']=True
                row['popups']=True
                row['preview']=q.get('preview') is True
            if not row.get('subscription'):return {'error':'请先绑定'}
            status=invoke([],dict(row,title='掌桌提醒',body='测试通知 · 这台 Mac 已连接'))
            if status not in (200,201,202):
                return {'error':'推送未被接受，请检查回执与网络（%s）'%status}
            if action=='bind':self.write(row)
            message='Apple 已接受测试通知，请检查锁屏或通知中心'
        elif action!='status':return {'error':'操作无效'}
        bound=bool(row.get('subscription'))
        return dict(key=row['public'],bound=bound,enabled=bound and row.get('enabled') is True,popups=bound and row.get('popups',False),preview=row.get('preview',False),
                    message=message or ('已绑定' if bound else '尚未绑定'))

    def notify(self,name,content,route="",popup_owner=None):
        row=self.read()
        if not row.get('subscription') or row.get('enabled') is not True:return 410
        if popup_owner and (row.get('owner')!=popup_owner or not row.get('popups')):return 410
        title=name if row.get('preview') else '掌桌提醒'
        if popup_owner and row.get('preview'):title='掌桌提醒 · '+name[:48]
        body=content['preview'] if row.get('preview') else ('轻点查看 Mac 上的提示' if popup_owner else '请打开掌桌查看关注窗口')
        if not row.get('preview'):
            body={'需要授权':'轻点进入高清桌面，查看授权请求','需要回答':'轻点返回原窗口回答问题','需要确认':'轻点返回原窗口确认操作','已完成':'本轮已结束，轻点查看结果','需要处理':'Mac 有待处理的弹窗，轻点查看'}.get(content['state'],body)
        try:
            code=invoke([],dict(row,route=route,title=title+' · '+content['state'],body=body))
            return 200 if code in (201,202) else code
        except (OSError,ValueError,sp.SubprocessError):
            return 503
