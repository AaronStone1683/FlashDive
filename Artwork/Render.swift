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

// A folded lightning bolt. The two horizontal planes form an italic F.
func mark(_ c: CGContext, in box: Box, white: Bool = false) {
    c.local {
        c.translateBy(x:box.minX,y:box.minY)
        c.scaleBy(x:box.width/1000,y:box.height/1000)
        let upper = CGMutablePath()
        upper.move(to:P(x:78,y:287))
        upper.addLine(to:P(x:221,y:111))
        upper.addQuadCurve(to:P(x:316,y:65),control:P(x:255,y:65))
        upper.addLine(to:P(x:952,y:65))
        upper.addQuadCurve(to:P(x:966,y:94),control:P(x:985,y:65))
        upper.addLine(to:P(x:834,y:256))
        upper.addQuadCurve(to:P(x:743,y:302),control:P(x:798,y:302))
        upper.addLine(to:P(x:95,y:318))
        upper.addQuadCurve(to:P(x:78,y:287),control:P(x:56,y:319))
        upper.closeSubpath()

        let lower = CGMutablePath()
        lower.move(to:P(x:14,y:592))
        lower.addLine(to:P(x:145,y:431))
        lower.addQuadCurve(to:P(x:238,y:386),control:P(x:181,y:386))
        lower.addLine(to:P(x:730,y:373))
        lower.addQuadCurve(to:P(x:744,y:402),control:P(x:765,y:372))
        lower.addLine(to:P(x:621,y:553))
        lower.addQuadCurve(to:P(x:529,y:601),control:P(x:583,y:600))
        lower.addLine(to:P(x:31,y:623))
        lower.addQuadCurve(to:P(x:14,y:592),control:P(x:-11,y:625))
        lower.closeSubpath()

        let tail = CGMutablePath()
        tail.move(to:P(x:345,y:482))
        tail.addLine(to:P(x:621,y:553))
        tail.addLine(to:P(x:132,y:961))
        tail.addQuadCurve(to:P(x:105,y:938),control:P(x:89,y:994))
        tail.closeSubpath()
        if white {
            c.setShadow(offset:CGSize(width:0,height:-19),blur:32,color:color(0x730229,0.32))
        }
        c.beginTransparencyLayer(auxiliaryInfo:nil)
        func plane(_ path:CGPath,_ colors:[Int],_ a:P,_ b:P) {
            c.local {
                c.addPath(path); c.clip()
                c.shade(colors.map { color($0) },a,b)
            }
        }
        plane(tail,white ? [0xff8145,0xffd29b,0xfff7ea] : [0x9b073a,0xfa3a18,0xff9a20],
              P(x:424,y:588),P(x:482,y:831))
        plane(lower,white ? [0xffffff,0xfff3db] : [0xff6017,0xf0183b],
              P(x:321,y:400),P(x:406,y:643))
        plane(upper,white ? [0xfff4d8,0xffffff,0xffffff] : [0xffac21,0xff6715,0xf52d24],
              P(x:154,y:37),P(x:883,y:316))
        c.endTransparencyLayer()
    }
}

func icon(_ c: CGContext) {
    let tile = CGPath(roundedRect:Box(x:100,y:100,width:824,height:824),cornerWidth:188,cornerHeight:188,transform:nil)
    c.local {
        c.setShadow(offset:CGSize(width:0,height:-16),blur:23,color:color(0x38100b,0.32))
        c.addPath(tile); c.setFillColor(color(0xf33f18)); c.fillPath()
    }
    c.addPath(tile); c.clip()
    c.shade([color(0xff9915),color(0xff5310),color(0xfa2822),color(0xc3064b)],
            P(x:275,y:70),P(x:708,y:944))
    c.light(184,142,624,475,0xffde72,0.65)
    c.light(800,880,580,490,0xad0035,0.55)
    c.local {
        c.addPath(tile); c.setLineWidth(13); c.replacePathWithStrokedPath(); c.clip()
        c.shade([color(0xfffcde,0.72),color(0xffffff,0.03),color(0x951020,0.22)],P(x:480,y:98),P(x:480,y:912))
    }
    mark(c,in:Box(x:223,y:211,width:604,height:624),white:true)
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
    let font=NSFont.systemFont(ofSize:141,weight:.bold)
    let line=CTLineCreateWithAttributedString(NSAttributedString(string:"FlashDive",
        attributes:[.font:font,.kern:-6.0,.foregroundColor:night ? NSColor.white:NSColor(srgbRed:0.12,green:0.09,blue:0.115,alpha:1)]))
    c.local {
        c.translateBy(x:279,y:320); c.scaleBy(x:1,y:-1)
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
    try render(media.appendingPathComponent(night ? "flashdive-night.png":"flashdive-day.png"),1600,540) { c in
        c.addPath(CGPath(roundedRect:Box(x:0,y:0,width:1600,height:540),cornerWidth:38,cornerHeight:38,transform:nil))
        c.clip()
        field(c,night:night)
        mark(c,in:Box(x:95,y:188,width:164,height:164))
        wordmark(c,night:night)
    }
}
