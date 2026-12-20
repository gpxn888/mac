import UIKit

extension Pad {
    var usingPad:Bool{desk.desktop && desk.trackpad && zoom<=1}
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
        pointer.frame=CGRect(origin:p,size:CGSize(width:20,height:26))
    }
    func movePointer(_ delta:CGPoint){
        motion.move(delta,in:desk.layer.frame.size,at:CACurrentMediaTime())
        let p=location(motion.position)
        // Pan only at the viewport edge. The click always uses the same
        // normalized point as the locally drawn cursor.
        shift.x+=min(max(16,p.x),bounds.width-16)-p.x
        shift.y+=min(max(16,p.y),bounds.height-16)-p.y
        revealEditor=false;setNeedsLayout();showPointer()
    }
    @objc func secondaryClick(_ g:UITapGestureRecognizer){
        guard usingPad else{return}
        desk.touch("right",coords(motion.position))
    }
    func relativePan(_ g:UIPanGestureRecognizer){
        let delta=g.translation(in:self)
        g.setTranslation(.zero,in:self)
        if g.state == .began{
            padFingers=g.numberOfTouches
            motion.begin(at:CACurrentMediaTime())
        }
        guard g.state == .began || g.state == .changed else{return}
        padFingers=max(padFingers,g.numberOfTouches)
        if padFingers==2{
            guard g.numberOfTouches==2 else{return}
            let dy=motion.scroll(delta.y)
            if dy != 0{
                var row=coords(motion.position)
                row["dy"]=dy;desk.touch("scroll",row)
            }
        }else{
            movePointer(delta)
            desk.touch("move",coords(motion.position))
        }
    }
    // Commit a drag as a single bounded operation. Disconnects and cancelled
    // gestures cannot leave the Mac with a pressed mouse button.
    func pointerDrag(_ g:UILongPressGestureRecognizer){
        let p=g.location(in:self)
        switch g.state{
        case .began:
            initial=desk.stamp;start=p
            dragPath=[motion.position]
            motion.begin(at:CACurrentMediaTime())
            UIImpactFeedbackGenerator(style:.light).impactOccurred()
        case .changed:
            guard !dragPath.isEmpty else{return}
            movePointer(CGPoint(x:p.x-start.x,y:p.y-start.y));start=p
            if dragPath.count>=49{dragPath=stride(from:0,to:dragPath.count,by:2).map{dragPath[$0]}}
            dragPath.append(motion.position)
        case .ended:
            defer{dragPath=[]}
            guard let first=dragPath.first,desk.stamp==initial else{return}
            var row=coords(first)
            if dragPath.count==1{desk.touch("right",row);return}
            row["path"]=dragPath.dropFirst().map{coords($0)}
            desk.touch("drag",row)
        default:dragPath=[]
        }
    }
}
