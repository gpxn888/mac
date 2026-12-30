// Desktop drag threshold and long-press mapping adapted from Guacamole
// Mouse.Touchscreen 1.6.0 (Apache-2.0). The Mac receives one complete drag.
import UIKit

extension Pad {
    var usingPad:Bool{desk.desktop && desk.trackpad}
    func preparePointer(){
        let shape=CAShapeLayer()
        let path=UIBezierPath()
        path.move(to:.zero)
        for p in [CGPoint(x:1,y:21),CGPoint(x:6,y:16),CGPoint(x:10,y:24),
                  CGPoint(x:14,y:22),CGPoint(x:10,y:14),CGPoint(x:18,y:14)]{path.addLine(to:p)}
        path.close()
        shape.path=path.cgPath;shape.strokeColor=UIColor.white.cgColor
        shape.lineWidth=1.5;shape.lineJoin = .round;shape.fillColor=UIColor.black.cgColor
        pointer.layer.addSublayer(shape)
        pointer.isUserInteractionEnabled=false
        addSubview(pointer)
    }
    func showPointer(){
        pointer.isHidden = !usingPad || !desk.ready
        guard !pointer.isHidden else{return}
        let p=location(motion.position)
        // Keep the arrow tip at the click position, even on the last pixel.
        pointer.bounds=CGRect(x:0,y:0,width:20,height:26)
        pointer.layer.anchorPoint = .zero
        pointer.layer.position=p
        pointer.transform=CGAffineTransform(scaleX:p.x>bounds.width-21 ? -1:1,y:p.y>bounds.height-27 ? -1:1)
    }
    func movePointer(_ delta:CGPoint){
        motion.move(delta,in:desk.layer.frame.size,at:CACurrentMediaTime(),precise:desk.precisePointer)
        revealEditor=false;setNeedsLayout();layoutIfNeeded()
    }
    func wheel(_ delta:CGPoint,at position:CGPoint){
        let step=motion.wheelDelta(delta)
        guard step.dx != 0 || step.dy != 0 else{return}
        var row=coords(position)
        row["dx"]=step.dx;row["dy"]=step.dy
        desk.touch("scroll",row)
    }
    @objc func secondaryClick(_ g:UITapGestureRecognizer){
        guard desk.desktop else{return}
        if usingPad{desk.touch("right",coords(motion.position))}
        else if let row=point(g.location(in:self)){desk.touch("right",row)}
    }
    func relativePan(_ g:UIPanGestureRecognizer){
        let delta=g.translation(in:self)
        g.setTranslation(.zero,in:self)
        if g.state == .began{motion.begin(at:CACurrentMediaTime())}
        guard g.state == .began || g.state == .changed else{return}
        movePointer(delta)
        desk.touch("move",coords(motion.position))
    }
    // Commit a drag as a single bounded operation. Disconnects and cancelled
    // gestures cannot leave the Mac with a pressed mouse button.
    func pointerDrag(_ g:UILongPressGestureRecognizer){
        let p=g.location(in:self)
        switch g.state{
        case .began:
            dragPath=[]
            guard desk.ready,usingPad || desk.layer.frame.contains(p),let origin=normalized(p) else{return}
            initial=desk.stamp;start=p
            dragPath=[usingPad ? motion.position:origin]
            motion.begin(at:CACurrentMediaTime())
            UIImpactFeedbackGenerator(style:.light).impactOccurred()
        case .changed:
            guard let first=dragPath.first,desk.stamp==initial,desk.ready else{dragPath=[];return}
            // Suppress hand tremor while holding for a context click.
            if dragPath.count==1 && hypot(p.x-start.x,p.y-start.y)<(usingPad ? 10:16){return}
            if usingPad{movePointer(CGPoint(x:p.x-start.x,y:p.y-start.y))}
            else{motion.position=normalized(p) ?? first}
            start=p
            if dragPath.count>=49{dragPath=stride(from:0,to:dragPath.count,by:2).map{dragPath[$0]}}
            dragPath.append(motion.position)
        case .ended:
            defer{dragPath=[]}
            guard let first=dragPath.first,desk.stamp==initial,desk.ready else{return}
            var row=coords(first)
            if dragPath.count==1{desk.touch("right",row);return}
            row["path"]=dragPath.dropFirst().map{coords($0)}
            desk.touch("drag",row)
        default:dragPath=[]
        }
    }
}
