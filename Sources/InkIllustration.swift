import AppKit

/// A single vector scene shares one playback track. Only the static finish is
/// rasterized. The nib traces the actual subpaths, including holes and curves.
struct InkIllustration {
    let image:CGImage
    let frame:CGRect
    let outline:CGPath
    static let catalog:[String:[[Int]]] = {
        guard let url=Bundle.main.url(forResource:"Sketches",withExtension:"json"),
              let bytes=try? Data(contentsOf:url,options:.mappedIfSafe),
              let items=try? JSONDecoder().decode([String:[[Int]]].self,from:bytes) else{return [:]}
        return items
    }()
    static func key(_ symbol:String)->String {
        symbol.unicodeScalars.first.map{String($0.value,radix:16)} ?? ""
    }
    static func make(_ symbol:String,tint:InkColor?,center:CGPoint,diameter:CGFloat,window:CGRect)throws->InkIllustration {
        guard symbol.count==1,let rows=catalog[key(symbol)],!rows.isEmpty,rows.count<=36 else{throw InkCommand.bad}
        let size=min(480,diameter,min(window.width,window.height)-24)
        guard size>=24 else{throw InkCommand.bad}
        let side=size+24
        let origin=CGPoint(x:max(window.minX,min(window.maxX-side,center.x-side/2)),
                           y:max(window.minY,min(window.maxY-side,center.y-side/2)))
        let frame=CGRect(origin:origin,size:CGSize(width:side,height:side))
        let pixels=Int(ceil(side*2))
        guard let ctx=CGContext(data:nil,width:pixels,height:pixels,bitsPerComponent:8,bytesPerRow:0,
                      space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{throw InkCommand.bad}
        ctx.scaleBy(x:CGFloat(pixels)/side,y:CGFloat(pixels)/side)
        ctx.translateBy(x:-origin.x,y:-origin.y)
        let outline=CGMutablePath()
        var parts=[(CGPath,NSColor,CGPathFillRule)]()
        for row in rows {
            guard row.count>=5,row.count<=4800 else{throw InkCommand.bad}
            let path=CGMutablePath()
            var i=2
            func point()throws->CGPoint {
                guard i+1<row.count,(-800...4000).contains(row[i]),(-800...4000).contains(row[i+1]) else{throw InkCommand.bad}
                defer{i+=2}
                return CGPoint(x:origin.x+12+size*CGFloat(row[i])/3200,y:origin.y+12+size*(1-CGFloat(row[i+1])/3200))
            }
            while i<row.count {
                let op=row[i];i+=1
                switch op {
                case 0:path.move(to:try point())
                case 1:path.addLine(to:try point())
                case 2:let a=try point(),b=try point();path.addCurve(to:try point(),control1:a,control2:b)
                case 3:let a=try point();path.addQuadCurve(to:try point(),control:a)
                case 4:path.closeSubpath()
                default:throw InkCommand.bad
                }
            }
            let rgb=row[0]
            let tone=NSColor(srgbRed:CGFloat((rgb>>16)&255)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
            parts.append((path,tone,row[1]==1 ? .evenOdd:.winding))
            outline.addPath(path)
        }
        // Recolor the dominant hue, preserving highlights and contrasting accents.
        let primary=parts.filter{$0.1.saturationComponent>0.22}.max{
            let a=$0.0.boundingBoxOfPath,b=$1.0.boundingBoxOfPath
            return a.width*a.height<b.width*b.height
        }?.1
        ctx.setShadow(offset:CGSize(width:0,height:-3),blur:7,color:CGColor(gray:0,alpha:0.42))
        ctx.beginTransparencyLayer(auxiliaryInfo:nil)
        ctx.setLineJoin(.round);ctx.setLineCap(.round)
        ctx.setStrokeColor(CGColor(gray:1,alpha:1));ctx.setLineWidth(max(4,size*0.039))
        ctx.addPath(outline);ctx.strokePath()
        for (path,tone,rule) in parts {
            var fill=tone
            if let tint,let primary,tone.saturationComponent>0.18 {
                let delta=abs(primary.hueComponent-tone.hueComponent)
                if min(delta,1-delta)<0.105 {
                    let base=tint.color
                    fill=NSColor(srgbRed:base.redComponent,green:base.greenComponent,blue:base.blueComponent,alpha:1)
                    let gain=tone.brightnessComponent-primary.brightnessComponent
                    fill=NSColor(calibratedHue:fill.hueComponent,saturation:max(0,min(1,fill.saturationComponent+(tone.saturationComponent-primary.saturationComponent)*0.65)),brightness:min(1,max(0.15,fill.brightnessComponent+gain)),alpha:1)
                }
            }
            let bounds=path.boundingBoxOfPath
            ctx.saveGState()
            ctx.addPath(path);ctx.clip(using:rule)
            ctx.setFillColor(fill.cgColor);ctx.fill(bounds)
            if bounds.height>6,let shine=CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB),
                  colors:[CGColor(srgbRed:1,green:1,blue:1,alpha:0.37),CGColor(srgbRed:1,green:1,blue:1,alpha:0),CGColor(srgbRed:0.08,green:0.03,blue:0.18,alpha:0.23)] as CFArray,locations:[0,0.46,1]) {
                ctx.drawLinearGradient(shine,start:CGPoint(x:bounds.minX+bounds.width*0.28,y:bounds.maxY),
                    end:CGPoint(x:bounds.minX+bounds.width*0.72,y:bounds.minY),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
            }
            ctx.restoreGState()
        }
        ctx.endTransparencyLayer()
        guard let image=ctx.makeImage() else{throw InkCommand.bad}
        return Self(image:image,frame:frame,outline:outline)
    }
}
