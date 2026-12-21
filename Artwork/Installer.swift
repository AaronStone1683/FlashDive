import AppKit

// Finder renders the app and Applications icons on top of this background.
let folder=URL(fileURLWithPath:CommandLine.arguments[1])
let ribbons=NSImage(contentsOfFile:"Assets/Day.png")!
let mark=NSImage(contentsOfFile:"Assets/Mark.png")!
let ink=NSColor(srgbRed:0.12,green:0.09,blue:0.115,alpha:1)
for scale in 1...2 {
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:640*scale,pixelsHigh:380*scale,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    let transform=NSAffineTransform()
    transform.scale(by:CGFloat(scale))
    transform.concat()
    NSColor.white.setFill()
    NSRect(x:0,y:0,width:640,height:380).fill()
    ribbons.draw(in:NSRect(x:0,y:-60,width:706,height:440))
    let panel=NSBezierPath(roundedRect:NSRect(x:48,y:46,width:544,height:192),xRadius:34,yRadius:34)
    NSColor.white.withAlphaComponent(0.88).setFill()
    panel.fill()
    mark.draw(in:NSRect(x:53,y:289,width:48,height:48))
    let font=NSFont.systemFont(ofSize:44,weight:.bold)
    ("FlashDive" as NSString).draw(at:NSPoint(x:110,y:287),withAttributes:[.font:font,.kern:-2.0,.foregroundColor:ink])
    let instruction="Drag FlashDive to Applications" as NSString
    let style:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:16,weight:.medium),.foregroundColor:ink]
    instruction.draw(at:NSPoint(x:56,y:255),withAttributes:style)
    let arrow=NSBezierPath()
    arrow.move(to:NSPoint(x:286,y:158))
    arrow.line(to:NSPoint(x:354,y:158))
    arrow.move(to:NSPoint(x:340,y:172))
    arrow.line(to:NSPoint(x:354,y:158))
    arrow.line(to:NSPoint(x:340,y:144))
    arrow.lineWidth=4
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(srgbRed:0.98,green:0.27,blue:0.09,alpha:1).setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let file=scale==1 ? "Install.png":"Install@2x.png"
    try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(file))
}
