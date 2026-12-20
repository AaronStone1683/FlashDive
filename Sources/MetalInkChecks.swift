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
    playback.append(marker,ttl:1,at:0,reduceMotion:false)
    func sample(_ time:Double)->InkFrame {
        var frame=InkFrame();playback.render(into:&frame,at:time);return frame
    }
    let half=sample(0.25)
    guard half.layers.count==1,let point=half.tip?.point,abs(point.x-310)<0.2 else{throw failure()}
    playback.hold(true,at:0.25)
    guard sample(1.25).tip==nil,sample(1.25).layers.count==1 else{throw failure()}
    playback.hold(false,at:1.25)
    guard sample(1.25).tip?.point==point,sample(1.55).tip != nil,sample(1.55).layers.count==1,
          sample(1.9).layers.count==2,sample(1.9).tip==nil,
          let opacity=sample(2.3).layers.first?.opacity,opacity>0,opacity<0.6 else{throw failure()}
    playback.prune(at:2.6)
    guard playback.strokes.count==1 else{throw failure()}
    playback.prune(at:4)
    guard playback.isEmpty else{throw failure()}
    playback.append(line,ttl:3,at:5,reduceMotion:true)
    guard sample(5).layers.count==1,sample(5).tip==nil,!playback.active(at:5) else{throw failure()}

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
    let batch=renderer.geometry(frame,frame:rect)
    guard let cmd=pipeline.encode(batch,to:texture,frame:rect,interactive:false) else{throw failure()}
    cmd.commit();cmd.waitUntilCompleted()
    guard cmd.status == .completed else{throw failure()}
    func pixel(_ x:Int,_ y:Int)->SIMD4<UInt8> {
        var value=SIMD4<UInt8>()
        texture.getBytes(&value,bytesPerRow:4,from:MTLRegionMake2D(x,y,1,1),mipmapLevel:0)
        return value
    }
    guard pixel(0,0).w==0,pixel(120,50).z>245,pixel(440,360).x>245,
          (95...99).contains(pixel(150,190).w),pixel(150,190)==pixel(250,190) else{throw failure()}
    print("METAL INK PASS · motion, interruption, fade, 2x negative origin, marker overlap and pen tip")
}
