import UIKit
import AVFoundation

extension Pad:UIEditMenuInteractionDelegate {
    func normalized(_ point:CGPoint)->CGPoint?{
        let box=desk.layer.frame
        guard box.width>0,box.height>0 else{return nil}
        return CGPoint(x:min(1,max(0,(point.x-box.minX)/box.width)),
                       y:min(1,max(0,(point.y-box.minY)/box.height)))
    }
    func coords(_ p:CGPoint)->Row{["x":Double(p.x),"y":Double(p.y)]}
    func location(_ p:CGPoint)->CGPoint{
        let box=desk.layer.frame
        return CGPoint(x:box.minX+p.x*box.width,y:box.minY+p.y*box.height)
    }
    func clearSelection(){
        edit.dismissMenu();pendingMenu=false;adjusting=nil;endpoints=[]
        for handle in handles{handle.isHidden=true}
    }
    func updateHandles(){
        guard endpoints.count==2 else{return}
        for i in handles.indices{
            let p=location(endpoints[i])
            handles[i].center=CGPoint(x:p.x,y:p.y+(i==0 ? -9:9))
            handles[i].isHidden=false
        }
    }
    func previewSelection(){
        guard !previewPending,endpoints.count==2,desk.stamp==initial,desk.ready,
              let item=desk.active,let client=desk.link,CACurrentMediaTime()-lastPreview>0.105 else{return}
        var q=coords(endpoints[0]);q["end"]=coords(endpoints[1])
        q["cmd"]="touch";q["kind"]="selectText";q["preview"]=true
        q["id"]=item.id;q["stamp"]=initial
        let previous=desk.input,g=desk.ticket
        previewPending=true;lastPreview=CACurrentMediaTime()
        desk.input=Task{ [weak self] in
            await previous?.value
            guard let self else{return}
            defer{self.previewPending=false}
            guard self.desk.ticket==g,self.desk.stamp==q["stamp"] as? String,
                  !self.endpoints.isEmpty,!Task.isCancelled else{return}
            _=try? await client.post(q)
        }
    }
    func commitSelection(){
        guard endpoints.count==2,initial==desk.stamp else{clearSelection();return}
        let a=endpoints[0],b=endpoints[1]
        menuPoint=CGPoint(x:(a.x+b.x)/2,y:min(a.y,b.y))
        var q=coords(a);q["end"]=coords(b)
        desk.touch("selectText",q)
    }
    func presentEdit(){
        guard desk.ready,window != nil else{return}
        let p=location(menuPoint)
        let anchor=CGPoint(x:max(10,min(bounds.width-10,p.x)),y:max(10,min(bounds.height-10,p.y)))
        edit.presentEditMenu(with:UIEditMenuConfiguration(identifier:nil,sourcePoint:anchor))
    }
    func editMenuInteraction(_ interaction:UIEditMenuInteraction,menuFor configuration:UIEditMenuConfiguration,
                             suggestedActions:[UIMenuElement])->UIMenu?{
        guard !desk.secureInput else{return nil}
        let stamp=desk.stamp
        func action(_ title:String,_ kind:String)->UIAction{
            UIAction(title:title){[weak self] _ in
                guard let self,self.desk.stamp==stamp else{return}
                self.clearSelection()
                if kind=="pasteMac"{self.desk.pasteMac();return}
                if kind=="paste"{
                    guard let text=UIPasteboard.general.string,!text.isEmpty else{self.desk.toast("剪贴板中没有文字");return}
                    self.desk.touch(kind,["text":text])
                }else{self.desk.touch(kind)}
            }
        }
        var items=[action("复制","copy")]
        if !desk.focus.isEmpty{
            if UIPasteboard.general.hasStrings{items.insert(action(desk.macCopy==nil ? "粘贴":"粘贴手机文字","paste"),at:endpoints.isEmpty ? 0:1)}
            items.append(action("全选","selectAll"))
        }
        if let copy=desk.macCopy{items.insert(action("粘贴"+copy.label,"pasteMac"),at:0)}
        return UIMenu(children:items)
    }
}
