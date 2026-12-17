import SwiftUI
import AVFoundation
import VisionKit

struct Scanner:UIViewControllerRepresentable{
    let found:(String)->Void
    final class Handler:NSObject,DataScannerViewControllerDelegate{
        var found:((String)->Void)?
        func dataScanner(_ scanner:DataScannerViewController,didAdd items:[RecognizedItem],allItems:[RecognizedItem]){
            for item in items {
                if case .barcode(let b)=item,let code=b.payloadStringValue,code.hasPrefix("palmdesk1:"){
                    scanner.stopScanning();found?(code);found=nil;break
                }
            }
        }
    }
    func makeCoordinator()->Handler{Handler()}
    func makeUIViewController(context:Context)->DataScannerViewController{
        let scanner=DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr])],isHighlightingEnabled:true)
        context.coordinator.found=found;scanner.delegate=context.coordinator
        DispatchQueue.main.async{do{try scanner.startScanning()}catch{found("")}}
        return scanner
    }
    func updateUIViewController(_ vc:DataScannerViewController,context:Context){}
}

final class Keyboard:UITextField,UITextFieldDelegate{
    weak var desk:Desk?
    override init(frame:CGRect){
        super.init(frame:frame);delegate=self
        autocorrectionType = .no;autocapitalizationType = .none
        smartQuotesType = .no;smartDashesType = .no
        addTarget(self,action:#selector(commit),for:.editingChanged)
    }
    required init?(coder:NSCoder){fatalError()}
    @objc func commit(){
        guard markedTextRange==nil,let value=text,!value.isEmpty else{return}
        text=""
        desk?.touch(value.utf8.count>1500 || value.contains("\n") ? "paste":"type",["text":value])
    }
    override func deleteBackward(){
        if hasText || markedTextRange != nil {super.deleteBackward()}else{desk?.touch("delete")}
    }
    func textFieldShouldReturn(_ field:UITextField)->Bool{desk?.touch("enter");return false}
}
final class Pad:UIView {
    let desk:Desk,keyboard=Keyboard(frame:.zero)
    var ratio:CGFloat=1,fill=false,zoom:CGFloat=1,shift=CGPoint.zero,start=CGPoint.zero,initial=""
    var editorKey="",revealEditor=false
    var savedShift=CGPoint.zero
    lazy var edit=UIEditMenuInteraction(delegate:self)
    var presented=0
    var handles=[UIView(),UIView()]
    var endpoints=[CGPoint]()
    var adjusting:Int?
    var menuPoint=CGPoint(x:0.5,y:0.5)
    var pendingMenu=false,previewPending=false
    var lastPreview:TimeInterval=0
    init(_ desk:Desk){
        self.desk=desk;presented=desk.editRequest;super.init(frame:.zero)
        desk.layer.videoGravity = .resize
        desk.layer.masksToBounds=true
        clipsToBounds=true;isMultipleTouchEnabled=true;layer.addSublayer(desk.layer)
        keyboard.desk=desk;keyboard.backgroundColor = .secondarySystemBackground
        addSubview(keyboard)
        addInteraction(edit)
        for handle in handles{
            handle.backgroundColor = .systemBlue
            handle.bounds=CGRect(x:0,y:0,width:13,height:13)
            handle.layer.cornerRadius=6.5
            handle.layer.borderWidth=1;handle.layer.borderColor=UIColor.white.cgColor
            handle.isUserInteractionEnabled=false;handle.isHidden=true
            addSubview(handle)
        }
        let back=UIScreenEdgePanGestureRecognizer(target:self,action:#selector(goBack))
        back.edges = .left
        addGestureRecognizer(back)
        let long=UILongPressGestureRecognizer(target:self,action:#selector(hold))
        let single=UITapGestureRecognizer(target:self,action:#selector(tap))
        single.require(toFail:long)
        let drag=UIPanGestureRecognizer(target:self,action:#selector(movePad))
        long.minimumPressDuration=0.36
        drag.require(toFail:back)
        drag.maximumNumberOfTouches=2
        addGestureRecognizer(single);addGestureRecognizer(long);addGestureRecognizer(drag)
        addGestureRecognizer(UIPinchGestureRecognizer(target:self,action:#selector(pinch)))
    }
    required init?(coder:NSCoder){fatalError()}
    override func layoutSubviews(){
        super.layoutSubviews()
        let w=bounds.width,h=bounds.height
        guard w>0,h>0,ratio>0 else{return}
        // Keep the original display scale while iOS reduces the keyboard safe area.
        let canvas=editorKey.isEmpty ? h:max(h,desk.viewport.height)
        let height=(fill ? max(w/ratio,canvas):min(w/ratio,canvas))*zoom,width=height*ratio
        if revealEditor{
            let anchor=desk.editorAnchor
            shift.y=h*0.12+(0.5-anchor.y)*height
            shift.x=(0.5-anchor.x)*width
            if h<desk.viewport.height-70{revealEditor=false}
        }
        let dx=max(0,(width-w)/2),dy=max(0,(height-h)/2)
        shift.x=min(dx,max(-dx,shift.x));shift.y=min(dy,max(-dy,shift.y))
        CATransaction.begin();CATransaction.setDisableActions(true)
        // Mask only the Mac window's transparent rounded corners, not the phone viewport.
        desk.layer.cornerRadius=min(36,ceil(20*width/max(1,desk.windowWidth))+2)
        desk.layer.frame=CGRect(x:(w-width)/2+shift.x,y:(h-height)/2+shift.y,width:width,height:height)
        CATransaction.commit()
        updateHandles()
        if pendingMenu{pendingMenu=false;presentEdit()}
        keyboard.frame=CGRect(x:0,y:h-1,width:1,height:1)
    }
    func point(_ p:CGPoint)->Row?{
        let f=desk.layer.frame
        guard f.contains(p) else{return nil}
        return ["x":(p.x-f.minX)/f.width,"y":(p.y-f.minY)/f.height]
    }
    @objc func tap(_ g:UITapGestureRecognizer){
        clearSelection()
        if let p=point(g.location(in:self)){desk.touch("tap",p)}
    }
    @objc func goBack(_ g:UIScreenEdgePanGestureRecognizer){
        if g.state == .ended && (g.translation(in:self).x>65 || g.velocity(in:self).x>420){desk.home()}
    }
    @objc func hold(_ g:UILongPressGestureRecognizer){
        let p=g.location(in:self)
        if g.state == .began{
            guard desk.ready,let origin=normalized(p) else{return}
            clearSelection();start=p;initial=desk.stamp;menuPoint=origin
            UIImpactFeedbackGenerator(style:.light).impactOccurred()
        }
        guard initial==desk.stamp,let end=normalized(p),let origin=normalized(start) else{return}
        if g.state == .cancelled{clearSelection();return}
        if hypot(p.x-start.x,p.y-start.y)>7 || !endpoints.isEmpty{
            endpoints=[origin,end];updateHandles();previewSelection()
        }
        if g.state == .ended{
            if endpoints.isEmpty{desk.touch("context",coords(origin))}
            else{commitSelection()}
        }
    }
    @objc func movePad(_ g:UIPanGestureRecognizer){
        let delta=g.translation(in:self)
        if g.state == .began{
            start=g.location(in:self);initial=desk.stamp
            let origin=CGPoint(x:start.x-delta.x,y:start.y-delta.y)
            adjusting=handles.indices.first{!handles[$0].isHidden && hypot(handles[$0].center.x-origin.x,handles[$0].center.y-origin.y)<29}
            if adjusting==nil{clearSelection()}else{edit.dismissMenu()}
        }
        if let i=adjusting,endpoints.count==2{
            if let n=normalized(g.location(in:self)){endpoints[i]=n;updateHandles();previewSelection()}
            if g.state == .ended{adjusting=nil;commitSelection()}
            if g.state == .cancelled{clearSelection()}
            return
        }
        if g.numberOfTouches==2{
            revealEditor=false
            shift.x+=delta.x;shift.y+=delta.y;setNeedsLayout()
        }else if g.state == .changed,initial==desk.stamp,var q=point(start),hypot(delta.x,delta.y)>=12{
            q["dx"]=Int(delta.x*2);q["dy"]=Int(delta.y*2);desk.touch("scroll",q)
        }else{return}
        g.setTranslation(.zero,in:self)
    }
    @objc func pinch(_ g:UIPinchGestureRecognizer){zoom=min(5,max(1,zoom*g.scale));g.scale=1;setNeedsLayout()}
}
struct Surface:UIViewRepresentable{
    @ObservedObject var desk:Desk
    func makeUIView(context:Context)->Pad{Pad(desk)}
    func updateUIView(_ pad:Pad,context:Context){
        let fill=desk.fill && !desk.childWindow
        if pad.ratio != desk.aspect || pad.fill != fill {
            pad.ratio=desk.aspect;pad.fill=fill;pad.zoom=1;pad.shift = .zero;pad.setNeedsLayout()
        }
        if pad.editorKey != desk.focus{
            if pad.editorKey.isEmpty{pad.savedShift=pad.shift}
            pad.editorKey=desk.focus
            pad.revealEditor = !desk.focus.isEmpty
            if desk.focus.isEmpty{pad.shift=pad.savedShift}
            pad.setNeedsLayout()
        }
        if desk.editRequest != pad.presented{
            pad.presented=desk.editRequest;pad.pendingMenu=true;pad.setNeedsLayout()
        }
        let k=pad.keyboard
        k.isHidden=desk.focus.isEmpty
        if k.isHidden{k.resignFirstResponder();k.text=""}
        else if !k.isFirstResponder{k.becomeFirstResponder()}
    }
    static func dismantleUIView(_ pad:Pad,coordinator:()){pad.desk.layer.removeFromSuperlayer()}
}
