import Foundation
import CoreGraphics

// Keep the Mac canvas at its pre-keyboard scale. Clamp pan against the actual
// unobscured rectangle, letting the editor move away from either edge.
struct Viewport {
    // Swift port of Apache Guacamole 1.6.0 guacClient.js scrollToMouse
    // (Apache-2.0). The local canvas offset runs opposite to DOM scrolling.
    static func follow(_ cursor:CGPoint,in viewport:CGSize,frame:CGRect)->CGPoint{
        func shift(_ position:CGFloat,_ length:CGFloat,_ extent:CGFloat)->CGFloat{
            guard extent>length,length>0 else{return 0}
            let margin=min(22,length/4)
            return min(max(margin,position),length-margin)-position
        }
        return CGPoint(x:shift(frame.minX+cursor.x*frame.width,viewport.width,frame.width),
                       y:shift(frame.minY+cursor.y*frame.height,viewport.height,frame.height))
    }
    // As in Guacamole's absolute zoom, keep the original content point under
    // the moving pinch center. UIKit supplies the cumulative magnification.
    static func pinchOffset(anchor:CGPoint,center:CGPoint,viewport:CGSize,frame:CGSize)->CGPoint{
        CGPoint(x:center.x-viewport.width/2+(0.5-anchor.x)*frame.width,
                y:center.y-viewport.height/2+(0.5-anchor.y)*frame.height)
    }
    static func frame(size:CGSize,ratio:CGFloat,baseHeight:CGFloat,zoom:CGFloat,
                      offset:inout CGPoint,anchor:CGPoint?,editing:Bool,desktop:Bool=false)->CGRect{
        let h=size.height,w=size.width
        let height=min(w/ratio,max(h,baseHeight))*zoom,width=height*ratio
        if let p=anchor{
            let center=CGPoint(x:width*(p.x-0.5)+w/2+offset.x,y:height*(p.y-0.5)+h/2+offset.y)
            let margin=min(52,h*0.27)
            if center.y>h-margin || center.y<margin{offset.y=(0.5-p.y)*height+h*0.06}
            if center.x>w-32 || center.x<32{offset.x=(0.5-p.x)*width}
        }
        let dx=(zoom>1 && !editing && !desktop ? abs(width-w)/2:max(0,(width-w)/2))+(editing ? 16:0)
        let dy=(zoom>1 && !editing && !desktop ? abs(height-h)/2:max(0,(height-h)/2))+(editing ? min(h*0.24,60):0)
        offset.x=min(dx,max(-dx,offset.x))
        offset.y=min(dy,max(-dy,offset.y))
        let left:CGFloat=(w-width)*0.5+offset.x
        let top:CGFloat=(h-height)*0.5+offset.y
        return CGRect(x:left,y:top,width:width,height:height)
    }
}

// Reserve the natural side gutters for controls and the camera cutout.
// On less elongated displays leave as much room as possible for the picture.
struct LandscapeLayout {
    let surface:CGRect
    let rail:CGRect
    init(size:CGSize,cutout:CGFloat,leading:Bool){
        let w=max(0,size.width),h=max(0,size.height)
        let strip=min(w/3,w>=740 ? 74:60)
        let opposite=min(w/3,max(0,cutout))
        let symmetric=w>=2*strip+16*h/9
        let margin=symmetric ? max(strip,opposite):opposite
        let reserved=symmetric ? margin:strip
        surface=CGRect(x:leading ? reserved:margin,y:0,width:w-margin-reserved,height:h)
        rail=CGRect(x:leading ? 0:w-strip,y:0,width:strip,height:h)
    }
}
