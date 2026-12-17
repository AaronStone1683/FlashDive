import AppKit
import CoreText

// Core Graphics uses a top-left drawing space for all the artwork.
let assets = URL(fileURLWithPath: CommandLine.arguments[1])
let media = URL(fileURLWithPath: CommandLine.arguments[2])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
typealias P = CGPoint
typealias Box = CGRect
func color(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16)/255, green: CGFloat(hex >> 8 & 255)/255,
            blue: CGFloat(hex & 255)/255, alpha: a)
}

func render(_ path: URL, _ width: Int, _ height: Int, _ paint: (CGContext) -> Void) throws {
    let c = CGContext(data:nil, width:width, height:height, bitsPerComponent:8,
                      bytesPerRow:0, space:space, bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x:0,y:CGFloat(height))
    c.scaleBy(x:1,y:-1)
    paint(c)
    let rep = NSBitmapImageRep(cgImage:c.makeImage()!)
    try rep.representation(using:.png,properties:[:])!.write(to:path,options:.atomic)
}

extension CGContext {
    func local(_ body: () -> Void) {
        saveGState()
        body()
        restoreGState()
    }
    func shade(_ colors: [CGColor], _ start: P, _ end: P, _ stops: [CGFloat]? = nil) {
        let gradient = CGGradient(colorsSpace:space, colors:colors as CFArray, locations:stops)!
        drawLinearGradient(gradient,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    }
    func light(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ tint: Int, _ a: CGFloat) {
        local {
            translateBy(x:x,y:y)
            scaleBy(x:w,y:h)
            let colors = [color(tint,a),color(tint,a*0.46),color(tint,0)]
            let gradient = CGGradient(colorsSpace:space,colors:colors as CFArray,locations:[0,0.46,1])!
            drawRadialGradient(gradient,startCenter:.zero,startRadius:0,endCenter:.zero,endRadius:1,options:[])
        }
    }
}

// A forward-leaning G. The return stroke folds over the lower arc.
func mark(_ c: CGContext, in box: Box, white: Bool = false) {
    c.local {
        c.translateBy(x:box.minX,y:box.minY)
        c.scaleBy(x:box.width/1000,y:box.height/1000)
        let path = CGMutablePath()
        path.move(to:P(x:952,y:246))
        path.addCurve(to:P(x:569,y:39),control1:P(x:896,y:110),control2:P(x:761,y:39))
        path.addCurve(to:P(x:33,y:572),control1:P(x:273,y:39),control2:P(x:33,y:284))
        path.addCurve(to:P(x:431,y:962),control1:P(x:33,y:820),control2:P(x:198,y:962))
        path.addCurve(to:P(x:929,y:586),control1:P(x:684,y:962),control2:P(x:860,y:824))
        path.addLine(to:P(x:968,y:443))
        path.addQuadCurve(to:P(x:948,y:417),control:P(x:975,y:417))
        path.addLine(to:P(x:559,y:417))
        path.addQuadCurve(to:P(x:522,y:437),control:P(x:535,y:417))
        path.addLine(to:P(x:413,y:586))
        path.addQuadCurve(to:P(x:427,y:612),control:P(x:397,y:612))
        path.addLine(to:P(x:678,y:612))
        path.addCurve(to:P(x:449,y:751),control1:P(x:630,y:703),control2:P(x:548,y:751))
        path.addCurve(to:P(x:274,y:571),control1:P(x:340,y:751),control2:P(x:274,y:680))
        path.addCurve(to:P(x:558,y:252),control1:P(x:274,y:403),control2:P(x:400,y:252))
        path.addCurve(to:P(x:715,y:332),control1:P(x:632,y:252),control2:P(x:682,y:281))
        path.addQuadCurve(to:P(x:754,y:346),control:P(x:728,y:354))
        path.addLine(to:P(x:940,y:279))
        path.addQuadCurve(to:P(x:952,y:246),control:P(x:962,y:271))
        path.closeSubpath()
        // The open slits broaden towards the trailing edge.
        let cuts = CGMutablePath()
        cuts.move(to:P(x:-50,y:567))
        cuts.addCurve(to:P(x:342,y:387),control1:P(x:118,y:556),control2:P(x:240,y:503))
        cuts.addLine(to:P(x:335,y:454))
        cuts.addCurve(to:P(x:-50,y:683),control1:P(x:242,y:579),control2:P(x:108,y:652))
        cuts.closeSubpath()
        cuts.move(to:P(x:-42,y:771))
        cuts.addCurve(to:P(x:365,y:533),control1:P(x:95,y:746),control2:P(x:225,y:698))
        cuts.addLine(to:P(x:369,y:591))
        cuts.addCurve(to:P(x:-42,y:888),control1:P(x:260,y:731),control2:P(x:121,y:840))
        cuts.closeSubpath()
        let silhouette = path.subtracting(cuts)
        if white {
            c.local {
                c.setShadow(offset:CGSize(width:0,height:-14),blur:27,color:color(0x7b1515,0.24))
                c.setFillColor(color(0xfff9ee))
                c.addPath(silhouette); c.fillPath()
            }
        }
        c.addPath(silhouette); c.clip()
        c.shade(white ? [color(0xffffff),color(0xffecdc),color(0xffffff)]
                      : [color(0xff8522),color(0xff4b17),color(0xe41b36)], P(x:280,y:40), P(x:648,y:983))
        let turn = CGMutablePath()
        turn.move(to:P(x:382,y:612))
        turn.addLine(to:P(x:678,y:612))
        turn.addCurve(to:P(x:225,y:956),control1:P(x:618,y:803),control2:P(x:429,y:958))
        turn.addLine(to:P(x:91,y:889))
        turn.closeSubpath()
        c.addPath(turn); c.clip()
        c.shade([color(white ? 0xe15819:0x861030,0.65),color(0xff5a29,0)],
                P(x:637,y:612),P(x:457,y:814))
    }
}

func icon(_ c: CGContext) {
    let tile = CGPath(roundedRect:Box(x:100,y:100,width:824,height:824),cornerWidth:188,cornerHeight:188,transform:nil)
    c.local {
        c.setShadow(offset:CGSize(width:0,height:-16),blur:23,color:color(0x38100b,0.32))
        c.addPath(tile); c.setFillColor(color(0xf33f18)); c.fillPath()
    }
    c.addPath(tile); c.clip()
    c.shade([color(0xffab30),color(0xff5817),color(0xfc391f),color(0xd81143)],
            P(x:275,y:70),P(x:708,y:944))
    c.light(184,142,624,475,0xffde72,0.46)
    c.light(800,880,580,490,0xad0035,0.34)
    c.local {
        c.addPath(tile); c.setLineWidth(13); c.replacePathWithStrokedPath(); c.clip()
        c.shade([color(0xfffcde,0.72),color(0xffffff,0.03),color(0x951020,0.22)],P(x:480,y:98),P(x:480,y:912))
    }
    mark(c,in:Box(x:202,y:206,width:620,height:612),white:true)
}

// The two edges of each ribbon are cubic Beziers. Interpolated fine
// strokes between them follow the twist rather than a fixed hatch angle.
struct Curve {
    let a,b,c,d: P
    init(_ ax:CGFloat,_ ay:CGFloat,_ bx:CGFloat,_ by:CGFloat,_ cx:CGFloat,_ cy:CGFloat,_ dx:CGFloat,_ dy:CGFloat) {
        a=P(x:ax,y:ay); b=P(x:bx,y:by); c=P(x:cx,y:cy); d=P(x:dx,y:dy)
    }
    func line(to other:Curve, at t:CGFloat) -> CGPath {
        func mix(_ p:P,_ q:P) -> P {P(x:p.x+(q.x-p.x)*t,y:p.y+(q.y-p.y)*t)}
        let path=CGMutablePath()
        path.move(to:mix(a,other.a))
        path.addCurve(to:mix(d,other.d),control1:mix(b,other.b),control2:mix(c,other.c))
        return path
    }
}

func ribbon(_ c:CGContext, _ upper:Curve, _ lower:Curve, _ colors:[CGColor],
            _ start:P, _ end:P, count:Int, contrast:CGFloat) {
    c.local {
        let path=CGMutablePath()
        path.addPath(upper.line(to:lower,at:0))
        path.addLine(to:lower.d)
        path.addCurve(to:lower.a,control1:lower.c,control2:lower.b)
        path.closeSubpath()
        c.addPath(path); c.clip()
        c.shade(colors,start,end)
        for i in 0...count {
            let u=CGFloat(i)/CGFloat(count)
            let t=0.5-0.5*cos(.pi*u)
            let opacity=contrast*(0.62+0.32*sin(0.073*CGFloat(i)))
            c.setStrokeColor(color(0xfff7da,opacity))
            c.setLineWidth(i%5==0 ? 1.3:0.8)
            c.addPath(upper.line(to:lower,at:t))
            c.strokePath()
        }
    }
}

func field(_ c:CGContext, night:Bool) {
    let base=night ? 0x19151c:0xfff7ee
    c.setFillColor(color(base)); c.fill(Box(x:0,y:0,width:1600,height:540))
    c.light(1380,177,995,743,night ? 0x9c1845:0xff8844,night ? 0.65:0.55)
    c.light(940,552,780,462,night ? 0x92231d:0xffb575,0.46)
    ribbon(c,Curve(460,635,1110,357,930,-75,1660,-114),
           Curve(665,670,1080,513,1170,93,1660,140),
           [color(0xff631d,0),color(0xff9136,0.5),color(0xffc460),color(0xff5725)],
           P(x:713,y:473),P(x:1490,y:-61),count:85,contrast:0.56)
    ribbon(c,Curve(365,609,1260,515,1020,-174,1650,-66),
           Curve(482,639,1480,637,861,420,1720,285),
           [color(0xff6413,0),color(0xff711e),color(0xff3d17),color(0xde103e),color(0x7a073e)],
           P(x:558,y:548),P(x:1484,y:155),count:135,contrast:0.48)
    ribbon(c,Curve(580,602,1284,518,1227,23,1670,66),
           Curve(833,674,1390,470,1358,643,1710,90),
           [color(0xffb236),color(0xff661d),color(0xff291f),color(0xca0742),color(0x500833)],
           P(x:1170,y:204),P(x:1400,y:543),count:95,contrast:0.47)
    ribbon(c,Curve(820,617,1420,523,1650,326,1670,-60),
           Curve(933,750,1600,725,1610,655,1780,144),
           [color(0xf9212f),color(0xff7432),color(0xffb158),color(0xff5c44)],
           P(x:1436,y:361),P(x:1600,y:579),count:88,contrast:0.47)
}

func wordmark(_ c:CGContext, night:Bool) {
    let font=NSFont.systemFont(ofSize:174,weight:.bold)
    let line=CTLineCreateWithAttributedString(NSAttributedString(string:"Glide",
        attributes:[.font:font,.kern:-8.0,.foregroundColor:night ? NSColor.white:NSColor(srgbRed:0.12,green:0.09,blue:0.115,alpha:1)]))
    c.local {
        c.translateBy(x:322,y:330); c.scaleBy(x:1,y:-1)
        c.textMatrix = .identity
        CTLineDraw(line,c)
    }
}

try render(assets.appendingPathComponent("Icon.png"),1024,1024,icon)
for night in [false,true] {
    try render(assets.appendingPathComponent(night ? "WhiteMark.png":"Mark.png"),768,768) { c in
        mark(c,in:Box(x:0,y:0,width:768,height:768),white:night)
    }
    try render(assets.appendingPathComponent(night ? "Night.png":"Day.png"),1600,680) { c in
        // Keep the centered console title clear and fade into its body.
        c.scaleBy(x:1,y:680/540)
        c.setFillColor(color(night ? 0x19151c:0xfff7ee))
        c.fill(Box(x:0,y:0,width:1600,height:540))
        c.local {
            c.translateBy(x:260,y:0)
            c.scaleBy(x:0.84,y:1)
            field(c,night:night)
        }
        let body = night ? 0x101521:0xf6f8fc
        c.shade([color(body,0),color(body,0.72),color(body)], P(x:0,y:270), P(x:0,y:540))
    }
    try render(media.appendingPathComponent(night ? "glide-night.png":"glide-day.png"),1600,540) { c in
        c.addPath(CGPath(roundedRect:Box(x:0,y:0,width:1600,height:540),cornerWidth:38,cornerHeight:38,transform:nil))
        c.clip()
        field(c,night:night)
        mark(c,in:Box(x:118,y:181,width:177,height:177))
        wordmark(c,night:night)
    }
}
