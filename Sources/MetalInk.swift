import AppKit
import Metal
import QuartzCore

/// Keep a vector representation for hit testing, undo, exporting and the
/// non-Metal path. Use the same arc length for both renderers. In particular
/// a moveTo in an arrow is not a line connecting the two tips.
struct InkTrace {
    struct Edge {
        let a,b:CGPoint
        let start,end:CGFloat
    }
    let edges:[Edge]
    var length:CGFloat {edges.last?.end ?? 0}

    init(_ path:CGPath) {
        var edges:[Edge]=[],position=CGPoint.zero,origin=CGPoint.zero
        func add(_ p:CGPoint) {
            let d=hypot(p.x-position.x,p.y-position.y)
            if d>0 && d.isFinite {
                let start=edges.last?.end ?? 0
                edges.append(Edge(a:position,b:p,start:start,end:start+d))
            }
            position=p
        }
        path.flattened(threshold:0.18).applyWithBlock { element in
            let e=element.pointee
            switch e.type {
            case .moveToPoint: position=e.points[0];origin=position
            case .addLineToPoint: add(e.points[0])
            case .closeSubpath: add(origin)
            default: break
            }
        }
        self.edges=edges
    }

    func prefix(_ fraction:CGFloat)->(CGPath,CGPoint?) {
        let result=CGMutablePath(),limit=fraction*length
        var tip:CGPoint?
        for edge in edges {
            if tip != edge.a {result.move(to:edge.a)}
            let t=max(0,min(1,(limit-edge.start)/(edge.end-edge.start)))
            let p=CGPoint(x:edge.a.x+t*(edge.b.x-edge.a.x),y:edge.a.y+t*(edge.b.y-edge.a.y))
            result.addLine(to:p)
            tip=p
            if limit<=edge.end {break}
        }
        return (result,tip)
    }
}

struct InkFrame {
    struct Layer {
        var stroke:InkStroke
        var opacity:CGFloat=1
        var partial:CGPath?
        var fill:CGFloat=0
    }
    var layers=[Layer]()
    var tip:(point:CGPoint,color:InkColor,opacity:CGFloat)?
    var interactive=false
}

/// A single tile-local pass. The second attachment only lives in tile memory.
/// It remembers the last stroke and its coverage, so the bends and overlapping
/// segments of one translucent marker don't repeatedly darken each other.
@MainActor final class MetalInkPipeline {
    static let shared=MetalInkPipeline()
    let device:MTLDevice
    private let queue:MTLCommandQueue
    private let pipeline:MTLRenderPipelineState
    private let atlas:MTLTexture

    private static let source="""
    #include <metal_stdlib>
    using namespace metal;
    struct Segment { float4 endpoints, style, rgba; };
    struct Vertex {
        float4 position [[position]];
        float4 endpoints [[flat]];
        float4 style [[flat]];
        float4 rgba [[flat]];
    };
    struct Tile {
        half4 paint [[color(0), raster_order_group(0)]];
        half2 covered [[color(1), raster_order_group(0)]];
    };
    vertex Vertex edge(uint v [[vertex_id]], uint index [[instance_id]],
                       device const Segment *segments [[buffer(0)]],
                       constant float4 &frame [[buffer(1)]], constant float2 &scale [[buffer(2)]]) {
        Segment s=segments[index];
        float2 a=(s.endpoints.xy-frame.xy)*scale;
        float2 b=(s.endpoints.zw-frame.xy)*scale;
        a.y=frame.w-a.y;
        b.y=frame.w-b.y;
        float2 tangent=b-a;
        tangent=length(tangent)<0.001 ? float2(1,0) : normalize(tangent);
        float2 normal=float2(-tangent.y,tangent.x);
        float r=s.style.x*scale.x;
        float2 xy=((v&1u) ? b : a) + (r+1.0)*(((v&1u) ? tangent : -tangent)+((v&2u) ? normal : -normal));
        Vertex out;
        out.position=float4(2.0*xy.x/frame.z-1.0,1.0-2.0*xy.y/frame.w,0,1);
        out.endpoints=float4(a,b);
        out.style=float4(r,s.style.yzw);
        out.rgba=s.rgba;
        return out;
    }
    fragment Tile stamp(Vertex v [[stage_in]], Tile tile, texture2d_array<half> nib [[texture(0)]]) {
        float2 d=v.endpoints.zw-v.endpoints.xy, p=v.position.xy-v.endpoints.xy;
        float t=saturate(dot(p,d)/max(dot(d,d),1e-6f));
        float dist=length(p-t*d);
        if (v.style.z>0) {
            constexpr sampler atlasSampler(coord::normalized,address::clamp_to_zero,filter::linear);
            float2 uv=0.5+p/(2*v.style.x);
            half4 ink=nib.sample(atlasSampler,uv,uint(v.style.z-1))*half(v.rgba.a);
            tile.paint=ink+tile.paint*(1-ink.a);
            return tile;
        }
        float coverage=saturate(v.style.x+0.5-dist);
        if (v.style.z<0) {
            float head=mix(-v.style.z,v.style.w,t);
            float spread=dist/v.style.x;
            coverage=head*head*max(0.0,exp(-4.0*spread*spread)-0.01832);
        }
        half tag=half(v.style.y);
        half alpha=half(coverage*v.rgba.a);
        half old=tile.covered.x==tag ? tile.covered.y : 0.0h;
        if (alpha<=old) discard_fragment();
        half amount=(alpha-old)/max(0.0001h,1.0h-old);
        tile.paint=mix(tile.paint,half4(half3(v.rgba.rgb),1.0h),amount);
        tile.covered=half2(tag,alpha);
        return tile;
    }
    """
    private init?() {
        guard let device=MTLCreateSystemDefaultDevice(),device.supportsFamily(.apple4),
              let queue=device.makeCommandQueue(),let atlas=InkNib.texture(device) else{return nil}
        self.atlas=atlas
        self.device=device
        self.queue=queue
        do {
            let library=try device.makeLibrary(source:Self.source,options:nil)
            let d=MTLRenderPipelineDescriptor()
            d.vertexFunction=library.makeFunction(name:"edge")
            d.fragmentFunction=library.makeFunction(name:"stamp")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            d.colorAttachments[1].pixelFormat = .rg16Float
            pipeline=try device.makeRenderPipelineState(descriptor:d)
        }catch {
            NSLog("FlashDive Metal pen unavailable, using CoreGraphics: %@",error.localizedDescription)
            return nil
        }
    }

    struct Segment {
        let endpoints,style,rgba:SIMD4<Float>
    }

    func encode(_ batch:[Segment],to target:MTLTexture,frame:CGRect,interactive:Bool)->MTLCommandBuffer? {
        guard frame.width>0,frame.height>0,let command=queue.makeCommandBuffer() else{return nil}
        let tile=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rg16Float,width:target.width,height:target.height,mipmapped:false)
        tile.storageMode = .memoryless
        tile.usage = .renderTarget
        guard let mask=device.makeTexture(descriptor:tile) else{return nil}
        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=target
        pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,interactive ? 0.012:0)
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture=mask
        pass.colorAttachments[1].loadAction = .clear
        pass.colorAttachments[1].storeAction = .dontCare
        guard let encoder=command.makeRenderCommandEncoder(descriptor:pass) else{return nil}
        defer{encoder.endEncoding()}
        if !batch.isEmpty {
            guard let buffer=batch.withUnsafeBytes({ bytes -> MTLBuffer? in
                guard let base=bytes.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:bytes.count,options:.storageModeShared)
            }) else{return nil}
            var viewport=SIMD4<Float>(Float(frame.minX),Float(frame.minY),Float(target.width),Float(target.height))
            var scale=SIMD2<Float>(Float(target.width)/Float(frame.width),Float(target.height)/Float(frame.height))
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setFragmentTexture(atlas,index:0)
            encoder.setVertexBytes(&viewport,length:MemoryLayout.size(ofValue:viewport),index:1)
            encoder.setVertexBytes(&scale,length:MemoryLayout.size(ofValue:scale),index:2)
            encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4,instanceCount:batch.count)
        }
        return command
    }
}

@MainActor final class MetalInk {
    private let pipeline:MetalInkPipeline
    let layer=CAMetalLayer()
    private var paths=[UUID:InkTrace]()
    private var failed=false

    init?() {
        guard let pipeline=MetalInkPipeline.shared else{return nil}
        self.pipeline=pipeline
        layer.device=pipeline.device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace=CGColorSpace(name:CGColorSpace.sRGB)
        layer.isOpaque=false
        layer.framebufferOnly=true
        layer.allowsNextDrawableTimeout=true
    }

    func geometry(_ snapshot:InkFrame,frame:CGRect)->[MetalInkPipeline.Segment] {
        var result=[MetalInkPipeline.Segment]()
        var current=[UUID:InkTrace]()
        func color(_ tone:InkColor,_ opacity:CGFloat)->SIMD4<Float> {
            let c=tone.color
            return SIMD4(Float(c.redComponent),Float(c.greenComponent),Float(c.blueComponent),Float(opacity))
        }
        for (idx,item) in snapshot.layers.enumerated() {
            let s=item.stroke
            guard frame.intersects(s.extent),item.opacity>0 else{continue}
            guard item.fill<1 else{continue}
            let rgba=color(s.color,item.opacity*(1-item.fill)*(s.marker ? 0.38:1))
            let trace:InkTrace
            if let partial=item.partial {trace=InkTrace(partial)}
            else {trace=paths[s.id] ?? InkTrace(s.path);current[s.id]=trace}
            let style=SIMD4<Float>(Float(s.width*0.5),Float(idx+1),0,0)
            // Glow follows the last part of the actual curve. Interpolate it
            // even when the path is one long, straight segment.
            if item.partial != nil,let tip=snapshot.tip,!s.marker {
                for e in trace.edges where e.end>trace.length-78 {
                    let a=Float(max(0.0001,1-(trace.length-e.start)/78))
                    let b=Float(1-(trace.length-e.end)/78)
                    let xy=SIMD4<Float>(Float(e.a.x),Float(e.a.y),Float(e.b.x),Float(e.b.y))
                    let halo=SIMD4<Float>(Float(s.width/2+11),-1,-a,b)
                    result.append(.init(endpoints:xy,style:halo,rgba:color(s.color,0.48*tip.opacity)))
                }
            }
            for e in trace.edges {
                let xy=SIMD4<Float>(Float(e.a.x),Float(e.a.y),Float(e.b.x),Float(e.b.y))
                result.append(.init(endpoints:xy,style:style,rgba:rgba))
            }
        }
        paths=current
        if let tip=snapshot.tip {
            let p=SIMD2<Float>(Float(tip.point.x+InkNib.centerOffset),Float(tip.point.y+InkNib.centerOffset))
            let xy=SIMD4<Float>(lowHalf:p,highHalf:p)
            let nib=SIMD4<Float>(Float(InkNib.side)/2,0,Float(InkNib.index(tip.color)+1),0)
            result.append(.init(endpoints:xy,style:nib,rgba:color(tip.color,tip.opacity)))
        }
        return result
    }

    func draw(_ snapshot:InkFrame,frame:CGRect,scale:CGFloat)->Bool {
        guard !failed else{return false}
        let size=CGSize(width:round(frame.width*scale),height:round(frame.height*scale))
        if layer.drawableSize != size {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contentsScale=scale
            layer.drawableSize=size
            CATransaction.commit()
        }
        guard let drawable=layer.nextDrawable(),
              let command=pipeline.encode(geometry(snapshot,frame:frame),to:drawable.texture,frame:frame,interactive:snapshot.interactive) else{return false}
        command.addCompletedHandler { [weak self] buffer in
            if buffer.status == .error {Task { @MainActor in self?.failed=true }}
        }
        command.present(drawable)
        command.commit()
        return true
    }
}

/// Sequential animation clock, independent of chunk arrival and display rate.
/// The hand owns the pen tip as long as a mouse drag remains in progress.
struct InkPlayback {
    private struct Track {
        let stroke:InkStroke
        let trace:InkTrace
        let begin,finish,release,expiry:TimeInterval
    }
    private var queue=[Track]()
    private var pausedAt:TimeInterval?
    private var offset:TimeInterval=0
    var strokes:[InkStroke] {queue.map(\.stroke)}
    var isEmpty:Bool {queue.isEmpty}

    mutating func hold(_ active:Bool,at now:TimeInterval) {
        if active {
            if pausedAt==nil {pausedAt=now}
        } else if let start=pausedAt {
            offset+=now-start
            pausedAt=nil
        }
    }
    private func clock(_ now:TimeInterval)->TimeInterval {(pausedAt ?? now)-offset}
    func remaining(at now:TimeInterval)->TimeInterval {
        max(0,(queue.last?.release ?? clock(now))-clock(now))
    }
    mutating func append(_ stroke:InkStroke,ttl:Double,at now:TimeInterval,reduceMotion:Bool) {
        let trace=InkTrace(stroke.path)
        guard !trace.edges.isEmpty else{return}
        let time=clock(now)
        let backlog=remaining(at:now)
        let begin=time+backlog
        let isLoop=stroke.tool == .ellipse || stroke.tool == .box ||
            (trace.length>60 && trace.edges.first?.a==trace.edges.last?.b)
        // Slow, legible single annotations. Let successive strokes become
        // more economical if the model has already queued a whole sketch.
        let base:Double=isLoop ? min(1.36,1.06+trace.length/3600):min(1.12,max(0.35,trace.length/555))
        let cadence=1+min(2.5,backlog*0.65)
        let art=stroke.illustration != nil
        let duration=reduceMotion ? 0:(art ? min(3.4,max(1.52,trace.length/850))/sqrt(cadence):max(0.21,base/cadence))
        let finish=begin+duration
        let release=finish+(reduceMotion ? 0:(art ? 0.38:0.145/cadence))
        queue.append(Track(stroke:stroke,trace:trace,begin:begin,finish:finish,release:release,
                           expiry:release+min(30,max(0.5,ttl))))
    }
    mutating func prune(at now:TimeInterval) {
        let time=clock(now)
        queue.removeAll{$0.expiry<=time}
    }
    func active(at now:TimeInterval)->Bool {
        let time=clock(now)
        return pausedAt==nil && queue.contains{time<$0.release || time>=$0.expiry-0.38}
    }
    func render(into frame:inout InkFrame,at now:TimeInterval) {
        let time=clock(now)
        for item in queue where time>=item.begin && time<item.expiry {
            if time<item.finish {
                let t=(time-item.begin)/(item.finish-item.begin)
                let eased=t-0.105*sin(2*CGFloat.pi*t)
                let (path,tip)=item.trace.prefix(eased)
                frame.layers.append(.init(stroke:item.stroke,partial:path))
                if let tip {frame.tip=(tip,item.stroke.color,min(1,(time-item.begin)/0.05))}
            }else{
                let tint=item.stroke.illustration == nil ? 0 : (time>=item.release ? 1:(time-item.finish)/(item.release-item.finish))
                frame.layers.append(.init(stroke:item.stroke,opacity:min(1,(item.expiry-time)/0.38),fill:tint*tint*(3-2*tint)))
                if time<item.release,let p=item.trace.edges.last?.b {
                    let t=(time-item.finish)/(item.release-item.finish)
                    frame.tip=(p,item.stroke.color,1-t*t*(3-2*t))
                }
            }
        }
        if pausedAt != nil {frame.tip=nil}
    }
}
