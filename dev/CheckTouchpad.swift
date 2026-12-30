import Foundation
import CoreGraphics
@main struct CheckTouchpad {
    static func main(){
        var motion=TouchpadMotion()
        motion.begin(at:1)
        let size=CGSize(width:500,height:350)
        motion.move(CGPoint(x:10,y:0),in:size,at:1.1)
        let slow=motion.position.x-0.5
        motion.begin(at:2)
        motion.move(CGPoint(x:10,y:0),in:size,at:2.016)
        precondition(motion.position.x-0.5>2*slow)
        motion.move(CGPoint(x:-2000,y:2000),in:size,at:2.1)
        precondition(motion.position==CGPoint(x:0,y:1))
        motion.begin(at:3)
        precondition(motion.scroll(15)==0 && motion.scroll(6) == -60)
        precondition(motion.scroll(-41)==120)
        motion.begin(at:4)
        precondition(motion.wheelDelta(CGPoint(x:19,y:-20)) == (0,60))
        precondition(motion.wheelDelta(CGPoint(x:2,y:19)) == (-60,0))
        motion.begin(at:5)
        precondition(motion.wheelDelta(CGPoint(x:0,y:1)) == (0,0))
        motion.position=CGPoint(x:0.5,y:0.5)
        motion.move(CGPoint(x:10,y:0),in:size,at:5.016,precise:true)
        precondition(abs(motion.position.x-0.5084)<0.00001)
        print("Pointer acceleration, edge clamp and two-finger wheel OK")
    }
}
