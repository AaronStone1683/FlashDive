import AppKit
let root=CommandLine.arguments[1]
typealias Point=CGPoint
typealias Rect=CGRect
func col(_ c:Int,_ a:CGFloat=1)->CGColor{
    CGColor(srgbRed:CGFloat((c>>16)&255)/255,green:CGFloat((c>>8)&255)/255,blue:CGFloat(c&255)/255,alpha:a)
}
var g: CGContext!
let srgb=CGColorSpace(name:CGColorSpace.sRGB)!
func draw(_ name:String,_ w:Int,_ h:Int,_ factor:Double,_ paint:()->Void){
    g=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:srgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.translateBy(x:0,y:CGFloat(h));g.scaleBy(x:factor,y:-factor)
    paint()
    let rep=NSBitmapImageRep(cgImage:g.makeImage()!)
    try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:root+"/"+name+".png"))
}
func shape(_ x:CGFloat,_ y:CGFloat,_ pts:[[CGFloat]])->CGPath {
    let p=CGMutablePath();p.move(to:Point(x:x,y:y))
    for a in pts {
        if a.count==2{p.addLine(to:Point(x:a[0],y:a[1]))}
        else{p.addCurve(to:Point(x:a[4],y:a[5]),control1:Point(x:a[0],y:a[1]),control2:Point(x:a[2],y:a[3]))}
    }
    p.closeSubpath();return p
}
func shade(_ path:CGPath?,_ colors:[CGColor],_ x:CGFloat,_ y:CGFloat,_ xx:CGFloat,_ yy:CGFloat,_ stops:[CGFloat]?=nil) {
    g.saveGState()
    if let path {g.addPath(path);g.clip()}
    let grad=CGGradient(colorsSpace:srgb,colors:colors as CFArray,locations:stops)!
    g.drawLinearGradient(grad,start:Point(x:x,y:y),end:Point(x:xx,y:yy),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    g.restoreGState()
}
func glow(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ color:Int,_ a:CGFloat) {
    g.saveGState();g.translateBy(x:x,y:y);g.scaleBy(x:w,y:h)
    let grad=CGGradient(colorsSpace:srgb,colors:[col(color,a),col(color,a*0.48),col(color,0)] as CFArray,locations:[0,0.45,1])!
    g.drawRadialGradient(grad,startCenter:.zero,startRadius:0,endCenter:.zero,endRadius:1,options:[])
    g.restoreGState()
}
func fill(_ path:CGPath,_ color:CGColor){g.setFillColor(color);g.addPath(path);g.fillPath()}
func outline(_ path:CGPath,_ color:CGColor,_ w:CGFloat){g.addPath(path);g.setStrokeColor(color);g.setLineWidth(w);g.strokePath()}
func bird(_ blue:Bool=false){
    // The trailing wing, folded tail and leading edge share a tapered silhouette.
    let far=shape(184,299,[[293,296,456,338,546,457],[578,573],[403,554],[333,473,233,432,181,308],[177,301,179,299,184,299]])
    let tail=shape(188,592,[[289,585,373,550,465,474],[541,590],[440,628,328,728,227,773],[218,776,219,769,224,762],[258,725,289,676,334,639],[296,624,231,614,188,602],[178,599,179,593,188,592]])
    let wing=shape(762,183,[[646,222,541,324,491,413],[432,519,345,545,268,572],[361,576,424,627,536,612],[658,595,741,611,825,702],[832,709,836,705,832,693],[807,542,724,467,613,435],[638,344,702,252,768,191],[774,185,772,180,762,183]])
    let tip=shape(268,572,[[368,573,437,624,536,612],[653,595,745,615,825,702],[757,621,677,565,564,554],[455,544,407,596,268,572]])
    let group=CGMutablePath();for p in [far,tail,wing]{group.addPath(p)}
    if !blue{
        g.saveGState();g.setShadow(offset:CGSize(width:0,height:-26),blur:30,color:col(0x092e96,0.44));fill(group,col(0x408bd9));g.restoreGState()
    }
    shade(far,blue ? [col(0x19bcff),col(0x2052f7)] : [col(0xfeffff),col(0x95eaff),col(0x509dff)],230,330,450,524)
    shade(tail,blue ? [col(0x1644e2),col(0x36ddff)] : [col(0x568aff),col(0x89edff),col(0xfaffff)],440,551,252,761)
    shade(wing,blue ? [col(0x36dbff),col(0x1575ff),col(0x1b39df)] : [col(0xffffff),col(0xffffff),col(0xd6edff)],532,286,647,679)
    shade(tip,blue ? [col(0x2954df,0.2),col(0x0922b7,0.8)] : [col(0x71c3fa,0.40),col(0xffffff,0.45)],449,587,716,603)
    if !blue{outline(wing,col(0xffffff,0.7),2)}
}
func icon(){
    let r=Rect(x:100,y:100,width:824,height:824)
    let mask=CGPath(roundedRect:r,cornerWidth:189,cornerHeight:189,transform:nil)
    g.saveGState();g.setShadow(offset:CGSize(width:0,height:-13),blur:23,color:col(0x071e5c,0.40));fill(mask,col(0x2975ef));g.restoreGState()
    g.saveGState();g.addPath(mask);g.clip()
    shade(nil,[col(0x5ae3ff),col(0x189afa),col(0x1654ef),col(0x2222be)],325,97,659,935)
    glow(210,91,649,419,0xe1ffff,0.45)
    glow(880,188,490,690,0x184dff,0.63)
    let wave=shape(30,724,[[344,723,412,313,973,273],[1080,980],[0,980]])
    shade(wave,[col(0x2cfbff,0.46),col(0x0682ff,0.03)],553,395,684,644)
    let depth=shape(2,912,[[272,842,468,515,1024,506],[1024,943],[0,946]])
    shade(depth,[col(0x042cc3,0.28),col(0x304bff,0.12)],555,598,654,869)
    glow(188,817,615,526,0x2ddaff,0.57)
    glow(907,811,610,353,0x5a1cdb,0.52)
    glow(786,923,493,109,0xacaaff,0.36)
    g.setLineWidth(16);outline(mask,col(0x071e6a,0.12),14)
    let edge=CGPath(roundedRect:r.insetBy(dx:5,dy:5),cornerWidth:184,cornerHeight:184,transform:nil)
    g.addPath(edge);g.setLineWidth(8);g.replacePathWithStrokedPath();g.saveGState();g.clip()
    shade(nil,[col(0xffffff,0.9),col(0xffffff,0.09),col(0xffffff,0.33)],400,100,533,920)
    g.restoreGState()
    g.translateBy(x:0,y:18)
    bird();g.restoreGState()
}
draw("Icon",1024,1024,1){icon()}
draw("Mark",768,704,1.11){g.translateBy(x:-160,y:-158);bird(true)}

// Layered, seeded alpine landscape. Everything is rendered offline at build time.
struct RNG {
    var seed:UInt64=33449
    mutating func next()->Double {
        seed=seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed>>32)/4294967296.0
    }
}
var rng=RNG()
func r()->Double {rng.next()}
func ridge(_ anchors:[Double],_ rough:Double,_ id:Int,_ light:Int,_ deep:Int,_ haze:Int){
    var p=[Double]()
    func split(_ a:Double,_ b:Double,_ level:Int,_ amp:Double){
        if level==0 {p.append(a);return}
        let m=(a+b)/2+(r()-0.5)*amp
        split(a,m,level-1,amp*0.61);split(m,b,level-1,amp*0.61)
    }
    for i in 1..<anchors.count {split(anchors[i-1],anchors[i],8,rough)}
    let scale=800.0/Double(p.count-1)
    let path=CGMutablePath()
    path.move(to:Point(x:0,y:350))
    for i in p.indices {path.addLine(to:Point(x:scale*Double(i),y:p[i]))}
    path.addLine(to:Point(x:800,y:350));path.closeSubpath()
    shade(path,[col(light),col(deep)],0,(p.min() ?? 0)-6,0,260)
    g.saveGState();g.addPath(path);g.clip()
    for i in stride(from:0,to:p.count-22,by:2){
        let x=scale*Double(i),y=p[i]
        let diff=p[i+20]-y
        let sun=x<400 ? diff>0:diff<0
        let length=6+32*r(),dx=(x<400 ? -1.0:1.0)*length*(r()*0.9+0.23)
        let s=shape(x,y,[[x+scale*13,p[i+13]],[x+dx,y+length]])
        shade(s,[col(sun ? 0xe3fdff:0x082c77,(sun ? 0.036:0.02)*min(abs(diff),4)),col(light,0)],x,y,x+dx,y+length)
    }
    glow(400,184,310,135,haze,0.74)
    for _ in 0..<23 {
        let x=r()*845-30
        let y=190+r()*54+Double(id)*5
        glow(x,y,r()*106+34,2+r()*11,haze,0.17)
    }
    g.restoreGState()
}
func sky(_ night:Bool) {
    rng.seed=92213
    shade(nil,night ? [col(0x101732),col(0x284482),col(0x8376b7),col(0xf1a69f)] : [col(0x87c2ff),col(0xbfe5ff),col(0xffefdf),col(0xfff8ea)],0,-12,0,205,[0,0.42,0.8,1])
    glow(419,128,288,184,night ? 0x6d69cc:0xffffff,night ? 0.37:0.66)
    glow(595,155,191,58,night ? 0xf6a2bf:0xffdfa3,0.5)
    if night {
        for _ in 0..<190 {
            let size=0.3+r()*1.1
            g.setFillColor(col(0xe6faff,r()*0.76));g.fillEllipse(in:Rect(x:r()*800,y:r()*145,width:size,height:size))
        }
    }
    let haze=night ? 0xae93dd:0xfff6ec
    let sun=night ? 0xdce8ff:0xfffce4
    glow(600,133,70,70,sun,0.44);glow(600,133,38,38,sun,0.62)
    g.setFillColor(col(sun));g.fillEllipse(in:Rect(x:586,y:119,width:28,height:28))
    for (x,y,w) in [(53.0,79.0,145.0),(725,83,123),(248,122,91),(87,97,102),(584,144,84),(786,102,101),(341,150,57)]{
        for _ in 0..<170 {
            let t=r()*2-1
            let d=(1-abs(t))*r()
            glow(x+t*w,y-10*d+2*r(),8+r()*30,0.3+r()*1.9+d*6,haze,night ? 0.024:0.088)
        }
    }
    // distant silhouettes
    func birds(_ x:Double,_ y:Double,_ w:Double,_ a:Double){
        g.saveGState();g.translateBy(x:x,y:y);g.scaleBy(x:w/22,y:w/22);g.rotate(by:a)
        fill(shape(0,0,[[6,0,8,2,11,4],[14,0,17,-1,22,-1],[17,1,14,3,11,7],[8,4,5,2,0,0]]),col(night ? 0xd3ebff:0x264777,0.68));g.restoreGState()
    }
    birds(145,117,17,-0.24);birds(171,101,12,0.16);birds(135,98,9,0.31)
    let colors=night ? [(0x8487c7,0xc4a2bf),(0x5967aa,0x9995c8),(0x334e91,0x7d81bc),(0x152e64,0x3a4685),(0x0c1738,0x293360)] : [(0xb8d9ef,0xffebd9),(0x95bdec,0xddecfa),(0x5e9fe2,0xd0e5fa),(0x2675cb,0xb4d2f5),(0x164ea9,0x5998dc)]
    let shapes:[[Double]]=[
      [115,134,123,153,143,166,161,171,150,160,172,158,170,142,151,125,112],
      [98,114,135,126,159,155,175,171,188,167,181,174,156,165,119,100,129],
      [120,145,157,165,188,182,195,202,206,196,191,189,166,144,150,134,117],
      [151,164,186,205,212,206,241,245,240,222,208,206,191,177,160,158,140],
      [173,195,202,229,254,261,271,280,274,271,270,250,225,210,201,177,168]]
    for i in 0..<5 {ridge(shapes[i],Double(21-i*3),i,colors[i].0,colors[i].1,night ? 0x9eade8:0xf4fbff)}
    let base=night ? 0x101521:0xf6f8fc
    shade(nil,[col(base,0),col(base,0.22),col(base,1)],0,193,0,333,[0,0.36,1])
    if let raw=g.data?.assumingMemoryBound(to:UInt8.self) {
        for y in 0..<g.height {
            for x in 0..<g.width {
                let i=y*g.bytesPerRow+x*4
                let delta=Int((r()-0.5)*7*min(1.0,Double(y)/190))
                for k in 0...2 {raw[i+k]=UInt8(clamping:Int(raw[i+k])+delta)}
            }
        }
    }
}
draw("Day",1600,680,2){sky(false)}
draw("Night",1600,680,2){sky(true)}
draw("WhiteMark",768,704,1.11){g.translateBy(x:-160,y:-158);bird()}
