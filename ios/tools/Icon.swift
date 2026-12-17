import Cocoa

for size in [120,152,167,180]{
    let pixels=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:pixels)
    let ctx=NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x:CGFloat(size)/120,y:CGFloat(size)/120)
    NSGradient(starting:NSColor(srgbRed:0.04,green:0.19,blue:0.29,alpha:1),ending:NSColor(srgbRed:0.03,green:0.61,blue:0.59,alpha:1))!.draw(in:NSRect(x:0,y:0,width:120,height:120),angle:55)
    func box(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ r:CGFloat,_ color:NSColor){
        color.setFill()
        NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r).fill()
    }
    let deep=NSColor(srgbRed:0.04,green:0.28,blue:0.34,alpha:1)
    let mint=NSColor(srgbRed:0.50,green:1,blue:0.84,alpha:1)
    box(17,37,80,58,10,.white);box(23,43,68,46,5,deep)
    box(49,29,12,10,1,.white);box(35,25,38,6,3,.white)
    box(62,17,46,66,11,deep);box(66,21,38,58,8,mint)
    box(79,70,12,4,2,deep);box(78,26,14,3,1.5,deep)
    try pixels.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"\(CommandLine.arguments[1])/Palm\(size).png"))
}
