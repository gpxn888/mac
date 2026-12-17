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
    init(_ desk:Desk){
        self.desk=desk;super.init(frame:.zero)
        clipsToBounds=true;isMultipleTouchEnabled=true;layer.addSublayer(desk.layer)
        keyboard.desk=desk;keyboard.backgroundColor = .secondarySystemBackground
        addSubview(keyboard)
        let long=UILongPressGestureRecognizer(target:self,action:#selector(hold))
        let single=UITapGestureRecognizer(target:self,action:#selector(tap))
        single.require(toFail:long)
        let drag=UIPanGestureRecognizer(target:self,action:#selector(movePad))
        drag.maximumNumberOfTouches=2
        addGestureRecognizer(single);addGestureRecognizer(long);addGestureRecognizer(drag)
        addGestureRecognizer(UIPinchGestureRecognizer(target:self,action:#selector(pinch)))
    }
    required init?(coder:NSCoder){fatalError()}
    override func layoutSubviews(){
        super.layoutSubviews()
        let w=bounds.width,h=bounds.height
        let height=(fill ? max(w/ratio,h):min(w/ratio,h))*zoom,width=height*ratio
        let dx=max(0,(width-w)/2),dy=max(0,(height-h)/2)
        shift.x=min(dx,max(-dx,shift.x));shift.y=min(dy,max(-dy,shift.y))
        CATransaction.begin();CATransaction.setDisableActions(true)
        desk.layer.frame=CGRect(x:(w-width)/2+shift.x,y:(h-height)/2+shift.y,width:width,height:height)
        CATransaction.commit()
        keyboard.frame=CGRect(x:8,y:h-32,width:max(0,w-16),height:32)
    }
    func point(_ p:CGPoint)->Row?{
        let f=desk.layer.frame
        guard f.contains(p) else{return nil}
        return ["x":(p.x-f.minX)/f.width,"y":(p.y-f.minY)/f.height]
    }
    @objc func tap(_ g:UITapGestureRecognizer){
        if let p=point(g.location(in:self)){desk.touch("tap",p)}
    }
    @objc func hold(_ g:UILongPressGestureRecognizer){
        let p=g.location(in:self)
        if g.state == .began{start=p;initial=desk.stamp}
        if g.state == .ended,initial==desk.stamp,var q=point(start),let end=point(p){
            q["end"]=end
            desk.touch(hypot(p.x-start.x,p.y-start.y)>8 ? "selectText":"context",q)
        }
    }
    @objc func movePad(_ g:UIPanGestureRecognizer){
        let delta=g.translation(in:self)
        if g.state == .began{start=g.location(in:self);initial=desk.stamp}
        if g.numberOfTouches==2{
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
        if pad.ratio != desk.aspect || pad.fill != desk.fill {
            pad.ratio=desk.aspect;pad.fill=desk.fill;pad.zoom=1;pad.shift = .zero;pad.setNeedsLayout()
        }
        let k=pad.keyboard
        k.isHidden=desk.focus.isEmpty
        if k.isHidden{k.resignFirstResponder();k.text=""}
        else if !k.isFirstResponder{k.becomeFirstResponder()}
    }
    static func dismantleUIView(_ pad:Pad,coordinator:()){pad.desk.layer.removeFromSuperlayer()}
}
