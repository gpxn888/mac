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
        // Only host the system keyboard and its IME. The Mac draws the text.
        textColor = .clear
        tintColor = .clear
        backgroundColor = .clear
        isAccessibilityElement=false
        font = .preferredFont(forTextStyle:.body)
        addTarget(self,action:#selector(commit),for:.editingChanged)
    }
    required init?(coder:NSCoder){fatalError()}
    // Some IMEs only unmark a candidate. Drain the same field once, including
    // an unmark with no subsequent editingChanged notification.
    override func unmarkText(){
        super.unmarkText()
        commit()
    }
    @objc func commit(){
        guard markedTextRange==nil,let value=text,!value.isEmpty else{return}
        text=""
        if isSecureTextEntry || desk?.secureInput==true{
            guard isSecureTextEntry,desk?.secureInput==true else{return}
            desk?.touch("type",["text":value])
        }else{
            desk?.touch(value.utf8.count>1500 || value.contains("\n") ? "paste":"type",["text":value])
        }
    }
    override func deleteBackward(){
        if hasText || markedTextRange != nil {super.deleteBackward()}else{desk?.touch("delete")}
    }
    func textFieldShouldReturn(_ field:UITextField)->Bool{
        if markedTextRange != nil{unmarkText();return false}
        commit();desk?.touch("enter");return false
    }
}
final class Pad:UIView,UIGestureRecognizerDelegate {
    private var movingCanvas=false
    private var pinching=false
    private var dragGesture:UIPanGestureRecognizer?
    private var zoomGesture:UIPinchGestureRecognizer?
    // Decline the double-tap recognizer before the first touch so that
    // single taps do not wait for UIKit's second-tap deadline.
    func gestureRecognizer(_ g:UIGestureRecognizer,shouldReceive touch:UITouch)->Bool{
        guard let tap=g as? UITapGestureRecognizer,tap.numberOfTapsRequired==2 else{return true}
        return usingPad || desk.doubleTapZoom
    }
    func gestureRecognizer(_ g:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer)->Bool{
        (g===dragGesture && other===zoomGesture) || (g===zoomGesture && other===dragGesture)
    }
    let desk:Desk,keyboard=Keyboard(frame:.zero)
    var motion=TouchpadMotion(),padFingers=0,dragPath=[CGPoint]()
    let pointer=UIView()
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
        keyboard.desk=desk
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
        preparePointer()
        let secondary=UITapGestureRecognizer(target:self,action:#selector(secondaryClick))
        secondary.numberOfTouchesRequired=2
        addGestureRecognizer(secondary)
        let back=UIScreenEdgePanGestureRecognizer(target:self,action:#selector(goBack))
        back.edges = .left;back.delegate=self
        addGestureRecognizer(back)
        let long=UILongPressGestureRecognizer(target:self,action:#selector(hold))
        let single=UITapGestureRecognizer(target:self,action:#selector(tap))
        let double=UITapGestureRecognizer(target:self,action:#selector(magnify))
        double.numberOfTapsRequired=2;double.delegate=self
        addGestureRecognizer(double)
        single.require(toFail:double);single.require(toFail:long)
        let drag=UIPanGestureRecognizer(target:self,action:#selector(movePad))
        long.minimumPressDuration=0.36
        drag.require(toFail:back)
        drag.maximumNumberOfTouches=2
        addGestureRecognizer(single);addGestureRecognizer(long);addGestureRecognizer(drag)
        let pinchGesture=UIPinchGestureRecognizer(target:self,action:#selector(pinch))
        drag.delegate=self;pinchGesture.delegate=self
        dragGesture=drag;zoomGesture=pinchGesture
        addGestureRecognizer(pinchGesture)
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
        let rect=Viewport.frame(size:bounds.size,ratio:ratio,
            baseHeight:editing ? desk.viewport.height:h,zoom:zoom,offset:&shift,
            anchor:revealEditor ? anchor:nil,editing:editing)
        CATransaction.begin();CATransaction.setDisableActions(true)
        // Mask only the Mac window's transparent rounded corners, not the phone viewport.
        desk.layer.cornerRadius=desk.desktop ? 0:min(36,ceil(20*rect.width/max(1,desk.windowWidth))+2)
        desk.canvas.frame=rect
        CATransaction.commit()
        showPointer()
        updateHandles()
        if pendingMenu{pendingMenu=false;presentEdit()}
        keyboard.frame=CGRect(x:-2,y:0,width:1,height:1)
    }
    func point(_ p:CGPoint)->Row?{
        let f=desk.layer.frame
        guard f.contains(p) else{return nil}
        return ["x":(p.x-f.minX)/f.width,"y":(p.y-f.minY)/f.height]
    }
    @objc func tap(_ g:UITapGestureRecognizer){
        clearSelection()
        if usingPad{desk.touch("tap",coords(motion.position));return}
        if let p=point(g.location(in:self)){desk.touch("tap",p)}
    }
    @objc func magnify(_ g:UITapGestureRecognizer){
        if usingPad{desk.touch("double",coords(motion.position));return}
        let p=g.location(in:self)
        guard desk.layer.frame.contains(p) else{return}
        scale(at:p,to:zoom>1.05 ? 1:2)
    }
    func scale(at p:CGPoint,to next:CGFloat){
        layoutIfNeeded();revealEditor=false
        if desk.desktop && zoom==1 && next>1{desk.toast(desk.doubleTapZoom ? "单指拖动画面 · 双击恢复":"单指拖动画面 · 双指捏合恢复")}
        let factor=next/zoom
        let old=desk.layer.frame
        shift=next==1 ? .zero:CGPoint(x:p.x+(old.midX-p.x)*factor-bounds.midX,
                                       y:p.y+(old.midY-p.y)*factor-bounds.midY)
        zoom=next;desk.zoom=next;setNeedsLayout()
    }
    override func gestureRecognizerShouldBegin(_ recognizer:UIGestureRecognizer)->Bool{
        if recognizer is UIScreenEdgePanGestureRecognizer && zoom>1{return false}
        return super.gestureRecognizerShouldBegin(recognizer)
    }
    func panCanvas(_ delta:CGPoint){
        revealEditor=false
        shift.x+=delta.x;shift.y+=delta.y
        setNeedsLayout();layoutIfNeeded()
    }
    @objc func goBack(_ g:UIScreenEdgePanGestureRecognizer){
        if g.state == .ended && (g.translation(in:self).x>65 || g.velocity(in:self).x>420){if desk.desktop{desk.returnFromDesktop()}else{desk.home()}}
    }
    @objc func hold(_ g:UILongPressGestureRecognizer){
        if usingPad{pointerDrag(g);return}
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
        if g.state == .began{movingCanvas=false}
        let delta=g.translation(in:self)
        // A zoomed desktop is a direct-touch viewport, including when the
        // unzoomed desktop uses relative trackpad mode.
        let directPan=desk.desktop && zoom>1
        if directPan || (g.numberOfTouches==2 && (zoom>1 || pinching || !usingPad)){movingCanvas=true}
        if movingCanvas || pinching{
            // Latch until both fingers are up. Never send the trailing finger to the Mac.
            if (directPan || g.numberOfTouches==2) && (g.state == .began || g.state == .changed){
                panCanvas(delta)
            }
            g.setTranslation(.zero,in:self)
            return
        }
        if usingPad{relativePan(g);return}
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
        if (g.state == .began || g.state == .changed || g.state == .ended),initial==desk.stamp,var q=point(start),hypot(delta.x,delta.y)>=1{
            q["dx"]=Int(delta.x*2);q["dy"]=Int(delta.y*2);desk.touch("scroll",q)
        }else{return}
        g.setTranslation(.zero,in:self)
    }
    @objc func pinch(_ g:UIPinchGestureRecognizer){
        pinching=g.state == .began || g.state == .changed
        guard pinching else{return}
        movingCanvas=true
        scale(at:g.location(in:self),to:min(5,max(1,zoom*g.scale)));g.scale=1
    }
}
struct Surface:UIViewRepresentable{
    @ObservedObject var desk:Desk
    var transferring:Bool
    func makeUIView(context:Context)->Pad{Pad(desk)}
    func updateUIView(_ pad:Pad,context:Context){
        pad.showPointer()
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
            pad.keyboard.text=""
            pad.editorKey=desk.focus
            pad.revealEditor = !desk.focus.isEmpty
            if desk.focus.isEmpty{pad.shift=pad.savedShift}
            pad.setNeedsLayout()
        }
        if desk.editRequest != pad.presented{
            pad.presented=desk.editRequest;pad.pendingMenu=true;pad.setNeedsLayout()
        }
        let k=pad.keyboard
        k.isHidden=desk.focus.isEmpty || transferring
        if k.isHidden{k.resignFirstResponder();k.text=""}
        else if !k.isFirstResponder{k.becomeFirstResponder()}
    }
    static func dismantleUIView(_ pad:Pad,coordinator:()){if pad.desk.canvas.superview===pad{pad.desk.canvas.removeFromSuperview()}}
}
