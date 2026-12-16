import AppKit

// Finder renders the app and Applications icons on top of this background.
let folder=URL(fileURLWithPath:CommandLine.arguments[1])
let mountain=NSImage(contentsOfFile:"Assets/Day.png")!
let bird=NSImage(contentsOfFile:"Assets/Mark.png")!
let ink=NSColor(srgbRed:0.06,green:0.16,blue:0.34,alpha:1)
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
    mountain.draw(in:NSRect(x:-130,y:0,width:900,height:382))
    NSColor.white.withAlphaComponent(0.32).setFill()
    NSRect(x:0,y:0,width:640,height:380).fill()
    let panel=NSBezierPath(roundedRect:NSRect(x:48,y:46,width:544,height:192),xRadius:34,yRadius:34)
    NSColor.white.withAlphaComponent(0.88).setFill()
    panel.fill()
    bird.draw(in:NSRect(x:233,y:287,width:53,height:50))
    let font=NSFont.systemFont(ofSize:44,weight:.bold)
    ("Glide" as NSString).draw(at:NSPoint(x:294,y:285),withAttributes:[.font:NSFont(descriptor:font.fontDescriptor.withDesign(.rounded)!,size:44) ?? font,.kern:-1.6,.foregroundColor:ink])
    let instruction="Drag Glide to Applications" as NSString
    let style:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:16,weight:.medium),.foregroundColor:ink]
    instruction.draw(at:NSPoint(x:round((640-instruction.size(withAttributes:style).width)/2),y:255),withAttributes:style)
    let arrow=NSBezierPath()
    arrow.move(to:NSPoint(x:286,y:158))
    arrow.line(to:NSPoint(x:354,y:158))
    arrow.move(to:NSPoint(x:340,y:172))
    arrow.line(to:NSPoint(x:354,y:158))
    arrow.line(to:NSPoint(x:340,y:144))
    arrow.lineWidth=4
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(srgbRed:0.18,green:0.46,blue:0.98,alpha:1).setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let file=scale==1 ? "Install.png":"Install@2x.png"
    try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(file))
}
