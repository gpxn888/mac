import Foundation
import CoreGraphics
@main struct CheckViewport {
    static func main(){
        for size in [CGSize(width:912,height:420),CGSize(width:844,height:390),
                     CGSize(width:667,height:375),CGSize(width:912,height:133)]{
            for leading in [false,true]{
                let layout=LandscapeLayout(size:size,cutout:size.width>700 ? 67:0,leading:leading)
                var offset=CGPoint.zero
                let frame=Viewport.frame(size:layout.surface.size,ratio:16/9,baseHeight:size.height,
                                         zoom:1,offset:&offset,anchor:nil,editing:false)
                    .offsetBy(dx:layout.surface.minX,dy:0)
                precondition(!layout.rail.intersects(frame))
                precondition(abs(frame.width/frame.height-16/9)<0.001)
                if size.width==912 && size.height==420{
                    precondition(abs(frame.height-420)<0.01 && abs(frame.midX-456)<0.01)
                    print("Landscape 3x",frame.width*3,frame.height*3)
                }
            }
        }
        for profile in ["usb","lan","direct","remote"]{
            for q in Quality.allCases{
                let expected:Quality = profile=="remote" ? .high:profile=="direct" ? .retina:.auto
                precondition(q.streamPreset(profile) == (q == .auto ? expected:q))
                let hd=q.forNotification(profile)
                if q == .auto{precondition(hd == expected)}
                precondition(hd == .high || hd == .retina || (hd == .auto && ["usb","lan"].contains(profile)))
                if q == .retina{precondition(hd == .retina)}
            }
        }
        for size in [CGSize(width:402,height:730),CGSize(width:726,height:402)]{
            for ratio:CGFloat in [0.56,16/9]{
                for zoom:CGFloat in [1.25,2,4]{
                    for x:CGFloat in [-1,1]{
                        for y:CGFloat in [-1,1]{
                            var offset=CGPoint(x:x*10000,y:y*10000)
                            let f=Viewport.frame(size:size,ratio:ratio,baseHeight:size.height,zoom:zoom,
                                                 offset:&offset,anchor:nil,editing:false)
                            precondition(abs(f.midX-size.width/2-x*abs(f.width-size.width)/2)<0.01)
                            precondition(abs(f.midY-size.height/2-y*abs(f.height-size.height)/2)<0.01)
                        }
                    }
                }
            }
        }
        print("Zoom pan 48")
        for size in [CGSize(width:402,height:730),CGSize(width:726,height:402)]{
            for zoom:CGFloat in [1,1.25,2,3,5]{
                var offset=CGPoint.zero
                func frame()->CGRect{
                    Viewport.frame(size:size,ratio:16/9,baseHeight:size.height,zoom:zoom,
                                   offset:&offset,anchor:nil,editing:false,desktop:true)
                }
                for n in [CGPoint.zero,CGPoint(x:1,y:1),CGPoint(x:0.5,y:0.5),CGPoint(x:1,y:0)]{
                    let move=Viewport.follow(n,in:size,frame:frame())
                    offset.x+=move.x;offset.y+=move.y
                    let f=frame(),point=CGPoint(x:f.minX+n.x*f.width,y:f.minY+n.y*f.height)
                    precondition(CGRect(origin:.zero,size:size).insetBy(dx:-0.01,dy:-0.01).contains(point))
                    if f.height<size.height{precondition(abs(f.midY-size.height/2)<0.01)}
                    let anchor=CGPoint(x:0.25,y:0.66)
                    let shift=Viewport.pinchOffset(anchor:anchor,center:point,viewport:size,frame:f.size)
                    precondition(abs(shift.x+size.width/2+(anchor.x-0.5)*f.width-point.x)<0.01)
                    precondition(abs(shift.y+size.height/2+(anchor.y-0.5)*f.height-point.y)<0.01)
                }
            }
        }
        print("Desktop follow and anchored pinch OK")
        var count=0
        for size in [CGSize(width:393,height:316),CGSize(width:760,height:108),CGSize(width:320,height:214)]{
            for ratio:CGFloat in [0.48,0.8,1.5,2.3]{
                for zoom:CGFloat in [1,1.5,2,5]{
                    for x:CGFloat in [0.01,0.42,0.98]{
                        for y:CGFloat in [0.01,0.45,0.99]{
                            var offset=CGPoint(x:75,y:-100)
                            let rect=Viewport.frame(size:size,ratio:ratio,baseHeight:size.height+300,zoom:zoom,
                                                    offset:&offset,anchor:CGPoint(x:x,y:y),editing:true)
                            let caret=CGPoint(x:rect.minX+x*rect.width,y:rect.minY+y*rect.height)
                            precondition(CGRect(origin:.zero,size:size).insetBy(dx:8,dy:8).contains(caret))
                            precondition(abs(rect.width/rect.height-ratio)<0.001)
                            count+=1
                        }
                    }
                }
            }
        }
        print("Visible editor and preserved aspect ratio",count)
    }
}
