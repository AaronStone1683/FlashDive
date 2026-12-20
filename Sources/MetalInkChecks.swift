import AppKit
import Metal

/// Invoked by the home check. Drive a deterministic clock without relying
/// on display refresh timings, then inspect a real offscreen Metal texture.
@MainActor func checkMetalInk()throws {
    func failure(_ line:Int = #line)->Problem {Problem("Screen pen rendering regression at \(line)")}
    let line=InkStroke(.pen,.coral,4,[CGPoint(x:10,y:100),CGPoint(x:610,y:100)])
    let marker=InkStroke(.marker,.amber,4,[CGPoint(x:20,y:120),CGPoint(x:300,y:120)])
    var playback=InkPlayback()
    playback.append(line,ttl:1,at:0,reduceMotion:false)
    let firstEnd=playback.remaining(at:0)
    playback.append(marker,ttl:1,at:0,reduceMotion:false)
    let lastEnd=playback.remaining(at:0)
    func sample(_ time:Double)->InkFrame {
        var frame=InkFrame();playback.render(into:&frame,at:time);return frame
    }
    let midway=(firstEnd-0.145)*0.5
    let half=sample(midway)
    guard half.layers.count==1,let point=half.tip?.point,abs(point.x-310)<0.2 else{throw failure()}
    playback.hold(true,at:midway)
    guard sample(1+midway).tip==nil,sample(1+midway).layers.count==1 else{throw failure()}
    playback.hold(false,at:1+midway)
    guard let afterHold=sample(1+midway).tip?.point,abs(afterHold.x-point.x)<0.001,
          let rest=sample(1+firstEnd-0.07).tip,rest.point.x==610,(0.2...0.8).contains(rest.opacity),
          let next=sample(1+firstEnd+0.01).tip,next.point.y==120,next.point.x<40,
          sample(1+lastEnd+0.001).tip==nil,playback.remaining(at:1+lastEnd+0.01)==0,
          let opacity=sample(1+lastEnd+0.8).layers.last?.opacity,opacity>0,opacity<0.6 else{throw failure()}
    playback.prune(at:2+firstEnd+0.01)
    guard playback.strokes.count==1 else{throw failure()}
    playback.prune(at:2+lastEnd+0.01)
    guard playback.isEmpty else{throw failure()}
    playback.append(line,ttl:3,at:5,reduceMotion:true)
    guard sample(5).layers.count==1,sample(5).tip==nil,!playback.active(at:5),playback.remaining(at:5)==0 else{throw failure()}
    var loop=InkPlayback()
    let oval=InkStroke(.ellipse,.green,4,[CGPoint(x:10,y:20),CGPoint(x:280,y:100)])
    loop.append(oval,ttl:10,at:0,reduceMotion:false)
    guard (1.22...1.45).contains(loop.remaining(at:0)) else{throw failure()}
    for _ in 0..<6 {loop.append(oval,ttl:10,at:0,reduceMotion:false)}
    guard loop.remaining(at:0)<6 else{throw failure()}
    guard MTLCreateSystemDefaultDevice()?.supportsFamily(.apple4)==true else{
        print("INK CLOCK PASS · CoreGraphics fallback, GPU unavailable");return
    }
    guard let pipeline=MetalInkPipeline.shared,let renderer=MetalInk() else{throw failure()}
    let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:600,height:400,mipmapped:false)
    desc.storageMode = .shared;desc.usage = .renderTarget
    guard let texture=pipeline.device.makeTexture(descriptor:desc) else{throw failure()}
    let rect=CGRect(x:-200,y:55,width:300,height:200)
    var frame=InkFrame()
    let pen=InkStroke(.pen,.coral,4,[CGPoint(x:-170,y:230),CGPoint(x:-20,y:230)])
    let wash=InkStroke(.marker,.amber,4,[CGPoint(x:-170,y:160),CGPoint(x:20,y:160),CGPoint(x:-140,y:160)])
    frame.layers=[.init(stroke:pen),.init(stroke:wash)]
    frame.tip=(CGPoint(x:20,y:75),.blue,1)
    let penBody=(480,316) // 20pt right and 22pt above the contact
    guard let cg=CGContext(data:nil,width:600,height:400,bitsPerComponent:8,bytesPerRow:2400,
                           space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{throw failure()}
    cg.scaleBy(x:2,y:2);cg.translateBy(x:-rect.minX,y:-rect.minY)
    InkNib.draw(frame,in:cg);cg.flush()
    guard let bytes=cg.data?.assumingMemoryBound(to:UInt8.self),
          bytes[(penBody.1*600+penBody.0)*4+3]>240 else{throw failure()}
    let batch=renderer.geometry(frame,frame:rect)
    guard let cmd=pipeline.encode(batch,to:texture,frame:rect,interactive:false) else{throw failure()}
    cmd.commit();cmd.waitUntilCompleted()
    guard cmd.status == .completed else{throw failure()}
    func pixel(_ x:Int,_ y:Int)->SIMD4<UInt8> {
        var value=SIMD4<UInt8>()
        texture.getBytes(&value,bytesPerRow:4,from:MTLRegionMake2D(x,y,1,1),mipmapLevel:0)
        return value
    }
    guard pixel(0,0).w==0,pixel(penBody.0,penBody.1).w>240,pixel(120,50).z>245,pixel(440,360).x>245,
          (95...99).contains(pixel(150,190).w),pixel(150,190)==pixel(250,190) else{throw failure()}
    print("METAL INK PASS · cadence, hand priority, fade, 2x negative origin, marker overlap, Metal + CG nib")
}
