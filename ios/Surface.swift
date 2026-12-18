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
        borderStyle = .roundedRect
        placeholder="在 Mac 上输入"
        font = .preferredFont(forTextStyle:.body)
        addTarget(self,action:#selector(commit),for:.editingChanged)
    }
    required init?(coder:NSCoder){fatalError()}
    private var recent=""
    func clearPreview(){
        recent="";text="";placeholder=isSecureTextEntry ? "密码输入 · 不显示内容":"在 Mac 上输入"
    }
    @objc func commit(){
        guard markedTextRange==nil,let value=text,!value.isEmpty else{return}
        if isSecureTextEntry || desk?.secureInput==true{
            clearPreview()
            guard desk?.secureInput==true else{return}
            desk?.touch("type",["text":value])
            return
        }
        recent=String((recent+value).suffix(22))
        text="";placeholder="已输入  "+recent
        desk?.touch(value.utf8.count>1500 || value.contains("\n") ? "paste":"type",["text":value])
    }
    override func deleteBackward(){
        if hasText || markedTextRange != nil {super.deleteBackward()}else if isSecureTextEntry{desk?.touch("delete")}else{recent=String(recent.dropLast());placeholder=recent.isEmpty ? "在 Mac 上输入":"已输入  "+recent;desk?.touch("delete")}
    }
    func textFieldShouldReturn(_ field:UITextField)->Bool{clearPreview();desk?.touch("enter");return false}
}
final class Pad:UIView {
    let desk:Desk,keyboard=Keyboard(frame:.zero)
    var ratio:CGFloat=1,zoom:CGFloat=1,shift=CGPoint.zero,start=CGPoint.zero,initial=""
    var editorKey="",revealEditor=false
    var savedShift=CGPoint.zero,anchor=CGPoint.zero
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
        clipsToBounds=true;isMultipleTouchEnabled=true;addSubview(desk.canvas)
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
        let double=UITapGestureRecognizer(target:self,action:#selector(magnify))
        double.numberOfTapsRequired=2
        addGestureRecognizer(double)
        single.require(toFail:double);single.require(toFail:long)
        let drag=UIPanGestureRecognizer(target:self,action:#selector(movePad))
        long.minimumPressDuration=0.36
        drag.require(toFail:back)
        drag.maximumNumberOfTouches=2
        addGestureRecognizer(single);addGestureRecognizer(long);addGestureRecognizer(drag)
        addGestureRecognizer(UIPinchGestureRecognizer(target:self,action:#selector(pinch)))
    }
    required init?(coder:NSCoder){fatalError()}
    override func didMoveToWindow(){
        super.didMoveToWindow()
        if window != nil{desk.floating.prepare()}
    }
    override func layoutSubviews(){
        super.layoutSubviews()
        let w=bounds.width,h=bounds.height
        guard w>0,h>0,ratio>0 else{return}
        let editing = !editorKey.isEmpty
        let inputHeight:CGFloat=editing ? min(42,h*0.28):0
        let usable=max(1,h-inputHeight)
        let rect=Viewport.frame(size:CGSize(width:w,height:usable),ratio:ratio,
            baseHeight:editing ? desk.viewport.height:h,zoom:zoom,offset:&shift,
            anchor:revealEditor ? anchor:nil,editing:editing)
        CATransaction.begin();CATransaction.setDisableActions(true)
        // Mask only the Mac window's transparent rounded corners, not the phone viewport.
        desk.layer.cornerRadius=desk.desktop ? 0:min(36,ceil(20*rect.width/max(1,desk.windowWidth))+2)
        desk.canvas.frame=rect
        CATransaction.commit()
        updateHandles()
        if pendingMenu{pendingMenu=false;presentEdit()}
        keyboard.frame=CGRect(x:8,y:usable,width:max(w-16,1),height:inputHeight)
    }
    func point(_ p:CGPoint)->Row?{
        let f=desk.layer.frame
        guard f.contains(p) else{return nil}
        return ["x":(p.x-f.minX)/f.width,"y":(p.y-f.minY)/f.height]
    }
    @objc func tap(_ g:UITapGestureRecognizer){
        clearSelection()
        if !keyboard.isHidden && keyboard.frame.contains(g.location(in:self)){return}
        if let p=point(g.location(in:self)){desk.touch("tap",p)}
    }
    @objc func magnify(_ g:UITapGestureRecognizer){
        let p=g.location(in:self)
        guard desk.layer.frame.contains(p),keyboard.isHidden || !keyboard.frame.contains(p) else{return}
        scale(at:p,to:zoom>1.05 ? 1:2)
    }
    func scale(at p:CGPoint,to next:CGFloat){
        let factor=next/zoom
        let old=desk.layer.frame
        shift=next==1 ? .zero:CGPoint(x:p.x+(old.midX-p.x)*factor-bounds.midX,
                                       y:p.y+(old.midY-p.y)*factor-bounds.midY)
        zoom=next;desk.zoom=next;setNeedsLayout()
    }
    @objc func goBack(_ g:UIScreenEdgePanGestureRecognizer){
        if g.state == .ended && (g.translation(in:self).x>65 || g.velocity(in:self).x>420){if desk.desktop{desk.returnFromDesktop()}else{desk.home()}}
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
    @objc func pinch(_ g:UIPinchGestureRecognizer){
        scale(at:g.location(in:self),to:min(5,max(1,zoom*g.scale)));g.scale=1
    }
}
struct Surface:UIViewRepresentable{
    @ObservedObject var desk:Desk
    func makeUIView(context:Context)->Pad{Pad(desk)}
    func updateUIView(_ pad:Pad,context:Context){
        let zoom:CGFloat=desk.zoom
        if pad.ratio != desk.aspect || pad.zoom != zoom {
            pad.ratio=desk.aspect;pad.zoom=zoom
            if zoom==1{pad.shift = .zero}
            pad.setNeedsLayout()
        }
        if pad.anchor != desk.editorAnchor{
            pad.anchor=desk.editorAnchor;pad.revealEditor = !desk.focus.isEmpty;pad.setNeedsLayout()
        }
        if pad.editorKey != desk.focus{
            if pad.editorKey.isEmpty{pad.savedShift=pad.shift}
            if pad.keyboard.isSecureTextEntry != desk.secureInput{
                pad.keyboard.resignFirstResponder()
                pad.keyboard.text=""
                pad.keyboard.isSecureTextEntry=desk.secureInput
                pad.keyboard.textContentType=desk.secureInput ? .password:nil
            }
            pad.keyboard.clearPreview()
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
    static func dismantleUIView(_ pad:Pad,coordinator:()){if pad.desk.canvas.superview===pad{pad.desk.canvas.removeFromSuperview()}}
}
