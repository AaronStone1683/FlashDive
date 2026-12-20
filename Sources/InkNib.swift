import AppKit
import Metal

/// One small, premultiplied sprite per color. Both renderers use the same
/// artwork and align the actual nib, rather than the image center, to the path.
@MainActor enum InkNib {
    static let side=80
    static let scale=3
    static let contact=18
    static let centerOffset=CGFloat(side/2-contact)
    private static let palette=InkColor.allCases
    private static let sprites=palette.map(makeImage)

    static func index(_ color:InkColor)->Int {palette.firstIndex(of:color) ?? 0}

    private static func makeImage(_ color:InkColor)->CGImage? {
        let size=side*scale
        guard let space=CGColorSpace(name:CGColorSpace.sRGB),
              let c=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,
                              space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
        c.scaleBy(x:CGFloat(scale),y:CGFloat(scale))
        c.translateBy(x:CGFloat(contact),y:CGFloat(contact))
        func rgb(_ value:Int,_ alpha:CGFloat=1)->CGColor {
            CGColor(srgbRed:CGFloat(value>>16)/255,green:CGFloat((value>>8)&255)/255,
                    blue:CGFloat(value&255)/255,alpha:alpha)
        }
        let tone=color.color.cgColor
        func tint(_ alpha:CGFloat)->CGColor {tone.copy(alpha:alpha) ?? tone}
        func gradient(_ colors:[CGColor])->CGGradient? {
            CGGradient(colorsSpace:space,colors:colors as CFArray,locations:nil)
        }
        func capsule(_ x:CGFloat,_ w:CGFloat,_ r:CGFloat,_ radius:CGFloat)->CGPath {
            CGPath(roundedRect:CGRect(x:x,y:-r,width:w,height:2*r),cornerWidth:radius,cornerHeight:radius,transform:nil)
        }
        func paint(_ path:CGPath,_ colors:[CGColor],radius:CGFloat=6.5) {
            guard let fill=gradient(colors) else{return}
            c.saveGState()
            c.addPath(path);c.clip()
            c.drawLinearGradient(fill,start:CGPoint(x:0,y:radius),end:CGPoint(x:0,y:-radius),options:[.drawsAfterEndLocation])
            c.restoreGState()
        }
        if let halo=gradient([tint(0.72),tint(0.22),tint(0)]) {
            c.drawRadialGradient(halo,startCenter:.zero,startRadius:0,endCenter:.zero,endRadius:14,options:[])
        }
        c.rotate(by:0.83)
        let black=rgb(0x0d1829)
        let white=rgb(0xffffff)
        let metal=[rgb(0x71849f),white,rgb(0xa4b4cc),rgb(0x53637a),rgb(0x202d41),rgb(0x9facc3)]
        let barrel=capsule(12,43,6.5,5)
        let cone=CGMutablePath()
        cone.move(to:CGPoint(x:2,y:1.5));cone.addLine(to:CGPoint(x:14,y:6.2))
        cone.addLine(to:CGPoint(x:16,y:5));cone.addLine(to:CGPoint(x:16,y:-5))
        cone.addLine(to:CGPoint(x:14,y:-6.2));cone.addLine(to:CGPoint(x:2,y:-1.5));cone.closeSubpath()
        c.saveGState()
        c.setShadow(offset:CGSize(width:1,height:-3),blur:4,color:rgb(0x081225,0.55))
        c.setFillColor(black);c.addPath(cone);c.addPath(barrel);c.fillPath(using:.winding)
        c.restoreGState()
        c.setFillColor(black);c.addPath(capsule(-0.8,7,1.9,1.7));c.fillPath()
        paint(cone,metal,radius:5.5)
        paint(barrel,[rgb(0x8d9cb5),white,rgb(0xf4f9ff),rgb(0xe6edf8),rgb(0xb8c9e0),rgb(0x748399),rgb(0xe1e9f4)])
        c.setStrokeColor(rgb(0x263656,0.60));c.setLineWidth(0.6)
        c.addPath(barrel);c.strokePath()
        for x:CGFloat in [14,46] {paint(capsule(x,1.8,6.5,0.2),metal)}
        for x:CGFloat in [16,43] {
            c.saveGState();c.setBlendMode(.multiply)
            c.setFillColor(tone);c.fill(CGRect(x:x,y:-6.4,width:2.9,height:12.8))
            c.restoreGState()
        }
        c.setFillColor(rgb(0xffffff,0.72))
        c.fill(CGRect(x:17,y:3.5,width:28,height:0.8))
        c.setFillColor(tone);c.addPath(capsule(-1.4,5.2,1.25,1.2));c.fillPath()
        return c.makeImage()
    }

    static func texture(_ device:MTLDevice)->MTLTexture? {
        let n=side*scale
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:n,height:n,mipmapped:false)
        d.textureType = .type2DArray
        d.arrayLength=sprites.count;d.usage = .shaderRead;d.storageMode = .shared
        guard let texture=device.makeTexture(descriptor:d) else{return nil}
        for (i,img) in sprites.enumerated() {
            guard let image=img,let data=image.dataProvider?.data,let bytes=CFDataGetBytePtr(data) else{return nil}
            texture.replace(region:MTLRegionMake2D(0,0,n,n),mipmapLevel:0,slice:i,withBytes:bytes,
                            bytesPerRow:image.bytesPerRow,bytesPerImage:image.bytesPerRow*n)
        }
        return texture
    }

    static func draw(_ frame:InkFrame,in ctx:CGContext) {
        guard let tip=frame.tip,let sprite=sprites[index(tip.color)] else{return}
        ctx.saveGState()
        ctx.setAlpha(tip.opacity)
        if let path=frame.layers.last?.partial {
            let tone=tip.color.color.cgColor
            ctx.saveGState()
            ctx.clip(to:CGRect(x:tip.point.x-60,y:tip.point.y-60,width:120,height:120))
            ctx.setShadow(offset:.zero,blur:8,color:tone)
            ctx.setLineWidth(2);ctx.setStrokeColor(tone)
            ctx.addPath(path);ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.draw(sprite,in:CGRect(x:tip.point.x-CGFloat(contact),y:tip.point.y-CGFloat(contact),
                                  width:CGFloat(side),height:CGFloat(side)))
        ctx.restoreGState()
    }
}
