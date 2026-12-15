"""Regression tests for navigation and content grouping. No live Mac actions."""
import unittest
from native_view import prepare

def widget(role, label, x=345, y=300, **props):
    return dict(dict(role='AX'+role,label=label,value='',x=x,y=y,w=110,h=25,sub='',block=0,region='',op='AXPress' if role in ('Button','Row','MenuItem') else '',key=str(x)+str(y)+label,parent='',side=False),**props)

def project(app,*rows):
    d=dict(rows=list(rows),title='Example',width=1280)
    prepare(d,app)
    return d['ui']

class RegionTests(unittest.TestCase):
    def test_scope(self):
        row=widget('Row','Thread 2h',12,316,selected=True)
        m=project('com.deepseek.dsh',row,widget('StaticText','Thread',42,320,parent=row['key']),widget('StaticText','2h',188,320,parent=row['key']),widget('Button','加载并跳转到第 3 轮',1233,315,side=True),widget('StaticText','正文'))
        self.assertEqual((m['nav'][0]['text'],m['nav'][0]['meta']),('Thread','2h'))
        self.assertEqual(len(m['jumps']),1)
        self.assertEqual(len(m['items']),1)
    def test_menu(self):
        m=project('com.deepseek.dsh',widget('TextArea','输入',400,700,op='edit'),widget('Button','选择模型',700,738),widget('MenuItem','模型',700,648),widget('Button','发送消息',987,736))
        self.assertEqual([a['text'] for a in m['tray']],['选择模型'])
        self.assertEqual(m['menu'][0]['text'],'模型')
        self.assertEqual(m['send']['text'],'发送消息')
        self.assertEqual(m['items'],[])
    def test_table(self):
        m=project('com.yynxxxxx.codexx',widget('Button','会话管理',14,245,side=True),widget('StaticText','测试一',333,381,region='AXTable',block=1),widget('Button','选项一',1270,381,region='AXTable',block=1),widget('StaticText','测试二',333,443,region='AXTable',block=2))
        self.assertEqual([[x['text'] for x in c['cells']] for c in m['items']],[['测试一','选项一'],['测试二']])
    def test_context(self):
        m=project('com.openai.codex',widget('Button','会话一',24,342,side=True,region='AXList'),widget('Button','置顶聊天',297,342,side=True),widget('Button','会话二',24,389,side=True,region='AXList'),widget('Button','归档聊天',336,389,side=True),widget('StaticText','消息',600,355))
        self.assertEqual([a['context'][0]['text'] for a in m['nav']],['置顶聊天','归档聊天'])
class AdaptiveTests(unittest.TestCase):
    def sample(self,width, height=800):
        scale=width/1200
        def control(role,text,x,y,w=120,**opts):
            return widget(role,text,int(x*scale),y,w=int(w*scale),**opts)
        return dict(width=width,height=height,title='Sample',containers=[
            dict(role='AXGroup',key='nav',x=0,y=0,w=int(260*scale),h=height),
            dict(role='AXList',key='list',x=int(268*scale),y=45,w=int(900*scale),h=550)],
            rows=[control('Button','Inbox',15,100),control('Button','Favorites',15,160),
                  control('StaticText','Title',308,150),control('TextArea','Reply',294,680,w=770,op='edit'),
                  control('Button','Action',370,735)])
    def test_no_bundle_switch(self):
        outputs=[]
        for app in ['org.example.new','com.deepseek.dsh','com.apple.systempreferences','random-v7']:
            d=self.sample(1200);prepare(d,app);outputs.append(d['ui'])
        self.assertTrue(all(u==outputs[0] for u in outputs))
    def test_resizing(self):
        for width in (610,1100,1600,2250):
            d=self.sample(width)
            prepare(d);ui=d['ui']
            self.assertEqual(ui['mode'],'chat')
            self.assertEqual([r['text'] for r in ui['nav']],['Inbox','Favorites'])
            self.assertEqual(ui['tray'][0]['text'],'Action')
            self.assertEqual(ui['field']['text'],'Reply')
    def test_same_app_different_page(self):
        d=self.sample(960);prepare(d,'org.example.new');self.assertEqual(d['ui']['mode'],'chat')
        d=self.sample(960);d['rows']=d['rows'][:2]+[widget('CheckBox','Notifications',360,210,op='AXPress')]
        prepare(d,'org.example.new')
        self.assertEqual(d['ui']['mode'],'form')
        self.assertIsNone(d['ui']['field'])
        self.assertEqual(d['ui']['items'][0]['text'],'Notifications')
    def test_layout_without_sidebar(self):
        d=dict(width=900,height=700,title='Web',containers=[dict(key='doc',role='AXWebArea',x=0,y=80,w=900,h=620)],rows=[
            widget('TextField','URL',70,20,w=490,region='AXToolbar',op='edit'),
            widget('Link','first',40,105,side=True,region='AXList'),widget('Link','second',290,105,side=True,region='AXList')])
        prepare(d)
        self.assertEqual(d['ui']['mode'],'browser')
        self.assertEqual(d['ui']['address']['text'],'URL')
        self.assertEqual(len(d['ui']['nav']),0)
    def test_visible_title_list(self):
        d=self.sample(1200)
        d['rows'][0]=widget('StaticText','One',x=17,y=80,canChoose=True,region='AXList')
        d['rows'][2]=widget('StaticText','Body',x=300,y=105,canChoose=True,region='AXList')
        prepare(d);self.assertEqual(d['ui']['nav'][0]['op'],'point')
        self.assertEqual(d['ui']['items'][0]['op'],'')
    def test_embedded_control_label(self):
        d=self.sample(1000)
        d['rows']=d['rows'][:2]+[widget('StaticText','Wifi',x=360,y=100,region='AXOutline',block=25),
          widget('CheckBox','',x=770,y=100,region='AXOutline',block=25,value='1',op='AXPress')]
        prepare(d);self.assertEqual(d['ui']['items'][0]['text'],'Wifi')
        self.assertEqual(len(d['ui']['items']),1)
    def test_no_opaque_auto_send(self):
        d=self.sample(1200);d['rows'].append(widget('Button','Send',x=550,y=20,op='AXPress'))
        prepare(d);self.assertIsNone(d['ui']['send'])


class GeneralWidgets(unittest.TestCase):
    def test_shuffled_sibling_grid(self):
        cells=[widget('Button',str(y*3+x),x*90,y*80,container=11,w=70,h=60) for y in range(3) for x in range(3)]
        ui=project('unknown',*reversed(cells))
        self.assertEqual(ui['items'][0]['type'],'matrix')
        self.assertEqual([r['key'] for line in ui['items'][0]['lines'] for r in line],[r['key'] for r in cells])
        self.assertEqual(len(ui['controls']),9)
    def test_unaligned_buttons_are_not_a_keypad(self):
        cells=[widget('Button',str(i),i*20,50*i,container=9) for i in range(9)]
        ui=project('unknown',*cells)
        self.assertEqual(len(ui['items']),9)
    def test_segmented_navigation(self):
        controls=[widget('RadioButton',str(i),i*110,30,sub='AXSegment',region='AXToolbar',op='AXPress',value=str(int(i==2))) for i in range(4)]
        ui=project('new',*controls)
        self.assertEqual(len(ui['tabs']),4)
        self.assertEqual([r['text'] for r in ui['tabs'] if r['selected']],['2'])
        self.assertFalse(ui['tools'])
    def test_nested_label(self):
        button=widget('Button','')
        label=widget('StaticText','Details',parent=button['key'])
        ui=project('new',button,label)
        self.assertEqual([(r['key'],r['text']) for r in ui['items']],[(button['key'],'Details')])
    def test_empty_editor_searchable(self):
        field=widget('TextField','',op='edit')
        ui=project('new',field)
        self.assertEqual(ui['controls'][0]['key'],field['key'])
        self.assertEqual(ui['controls'][0]['value'],'')

if __name__=='__main__':unittest.main()
