import Foundation
import CoreGraphics
@main struct CheckViewport {
    static func main(){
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
