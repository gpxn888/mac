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
        print("Pointer acceleration, edge clamp and two-finger wheel OK")
    }
}
