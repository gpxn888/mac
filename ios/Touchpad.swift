// Adapted from Apache Guacamole 1.6.0, Mouse.js (Guacamole.Mouse.Touchpad).
// Copyright 2020 The Apache Software Foundation. Apache-2.0, see ThirdParty/Guacamole.
// Swift port: UIKit supplies gesture classification and deltas in points.
// Limit peak velocity and keep the cursor in normalized desktop coordinates.
import Foundation

struct TouchpadMotion {
    var position=CGPoint(x:0.5,y:0.5)
    private var distance:CGFloat=0
    private var began:TimeInterval=0
    private var wheel:CGFloat=0,horizontal:CGFloat=0

    mutating func begin(at time:TimeInterval){
        began=time;distance=0;wheel=0;horizontal=0
    }
    mutating func move(_ delta:CGPoint,in size:CGSize,at time:TimeInterval,precise:Bool=false){
        guard size.width>0,size.height>0 else{return}
        distance+=abs(delta.x)+abs(delta.y)
        let velocity=distance/CGFloat(max(16,(time-began)*1000))
        let scale:CGFloat=precise ? 0.42:1+min(velocity,3)
        position.x=max(0,min(position.x+delta.x*scale/size.width,1))
        position.y=max(0,min(position.y+delta.y*scale/size.height,1))
    }
    mutating func wheelDelta(_ delta:CGPoint)->(dx:Int,dy:Int){
        horizontal+=delta.x
        let steps=Int(horizontal/20)
        horizontal-=CGFloat(steps)*20
        return (-steps*60,scroll(delta.y))
    }
    mutating func scroll(_ dy:CGFloat)->Int{
        wheel+=dy
        let steps=Int(wheel/20)
        wheel-=CGFloat(steps)*20
        return -steps*60
    }
}
