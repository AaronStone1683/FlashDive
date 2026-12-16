import AppKit
import SwiftUI

struct ResultRow:Identifiable {
    let id:Int
    let delay:Double
    let scan:Double
    let hit:Bool
}
final class Trial:ObservableObject {
    weak var board:Board?
    @Published var rows:[ResultRow]=[]
    @Published var running=false
    @Published var message="随机亮起一个青色目标，自动定位并点击"
    @Published var cross=false
    var total:Int {cross ? 5:12}
    var auto=true
    func start(auto:Bool=true){
        guard let board, !running else{return}
        cross=false;self.auto=auto;rows=[];running=true
        message=auto ? "识别青色圆点 · 等待首帧":"看到青色圆点后，请手动点击"
        board.cycle()
    }
    func end(){
        running=false;board?.stop()
        message=rows.count==total ? "本轮完成 · 命中 \(rows.filter{$0.hit}.count) / \(total)" : "已停止"
    }
    func percent(_ q:Double)->String {
        let a=rows.filter{$0.hit}.map{$0.delay}.sorted()
        if a.isEmpty{return "—"}
        if q==0.5 {return String(format:"%.1f",(a[a.count/2]+a[(a.count-1)/2])/2)}
        return String(format:"%.1f",a[max(0,Int(ceil(q*Double(a.count)))-1)])
    }
    func export(_ url:URL) throws {
        try ("round,mode,draw_to_event_ms,read_and_scan_ms,hit\n"+rows.map{"\($0.id),\(cross ? "window":auto ? "auto":"human"),\($0.delay),\($0.scan),\($0.hit)"}.joined(separator:"\n")).write(to:url,atomically:true,encoding:.utf8)
    }
}
enum Tracker {
    // Only takes pixels. Never receives the generator's target or scene coordinates.
    static func locate(_ cg:CGImage)->CGPoint? {
        let w=cg.width,h=cg.height
        var rgb=[UInt8](repeating:0,count:w*h*4)
        return rgb.withUnsafeMutableBytes { (raw:UnsafeMutableRawBufferPointer)->CGPoint? in
            guard let bitmap=CGContext(data:raw.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return nil}
            bitmap.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
            let p=raw.bindMemory(to:UInt8.self)
            var sx=0,sy=0,n=0
            for y in stride(from:0,to:h,by:3){
                for x in stride(from:0,to:w,by:3){
                    let i=(y*w+x)*4
                    if p[i]<105 && p[i+1]>205 && p[i+2]>135 {
                        sx+=x;sy+=y;n+=1
                    }
                }
            }
            guard n>12 else{return nil}
            return CGPoint(x:Double(sx)/Double(n*w),y:Double(sy)/Double(n*h))
        }
    }
}
final class Board:NSView {
    weak var trial:Trial?
    private var target:CGPoint?
    private var previous:CGPoint?
    private var gen=0
    private var t0=0.0
    private var scanTime=0.0
    private var trace=[CGPoint]()
    override var isFlipped:Bool{true}
    override var acceptsFirstResponder:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func draw(_ dirtyRect:NSRect){
        NSColor(srgbRed:0.065,green:0.092,blue:0.132,alpha:1).setFill();bounds.fill()
        NSColor.white.withAlphaComponent(0.15).setFill()
        for i in stride(from:12,to:Int(bounds.width),by:20){
            for j in stride(from:12,to:Int(bounds.height),by:20){NSRect(x:CGFloat(i),y:CGFloat(j),width:1.5,height:1.5).fill()}
        }
        let mint=NSColor(srgbRed:0.21,green:0.95,blue:0.76,alpha:1)
        let path=NSBezierPath()
        for (i,p) in trace.enumerated(){if i==0{path.move(to:p)}else{path.line(to:p)}}
        mint.withAlphaComponent(0.25).setStroke();path.lineWidth=1.5;path.stroke()
        for p in trace {
            mint.withAlphaComponent(0.5).setFill()
            NSBezierPath(ovalIn:NSRect(x:p.x-3,y:p.y-3,width:6,height:6)).fill()
        }
        let idle=trial?.running != true && trace.isEmpty
        let c=target ?? (idle ? CGPoint(x:bounds.width*0.61,y:bounds.height*0.43):nil)
        if idle {
            let pts=[CGPoint(x:bounds.width*0.22,y:bounds.height*0.6),CGPoint(x:bounds.width*0.37,y:bounds.height*0.33),CGPoint(x:bounds.width*0.47,y:bounds.height*0.67),c!]
            let guide=NSBezierPath();guide.move(to:pts[0])
            for p in pts {
                guide.line(to:p)
                mint.withAlphaComponent(0.6).setFill()
                NSBezierPath(ovalIn:NSRect(x:p.x-4,y:p.y-4,width:8,height:8)).fill()
            }
            guide.setLineDash([5,5],count:2,phase:0);mint.withAlphaComponent(0.42).setStroke();guide.stroke()
        }
        if let p=c {
            for r:CGFloat in [33,24,15] {
                let b=NSBezierPath(ovalIn:NSRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2))
                mint.withAlphaComponent(r==15 ? 1:0.12).setFill();b.fill()
                if r==24{mint.withAlphaComponent(0.48).setStroke();b.stroke()}
            }
            NSColor.black.withAlphaComponent(0.72).setFill()
            NSBezierPath(ovalIn:NSRect(x:p.x-4,y:p.y-4,width:8,height:8)).fill()
        }
    }
    func resetPath(){trace=[];needsDisplay=true}
    func stop(){gen+=1;target=nil;needsDisplay=true}
    func cycle(){
        guard let trial,trial.running else{return}
        if trial.rows.isEmpty{trace=[]}
        gen+=1;let g=gen
        target=nil;needsDisplay=true
        DispatchQueue.main.asyncAfter(deadline:.now()+Double.random(in:0.22...0.58)){[weak self] in
            guard let self,g==self.gen,self.bounds.width>85,self.bounds.height>85 else{return}
            var p=CGPoint.zero
            for _ in 0..<10 {
                p=CGPoint(x:.random(in:40...(self.bounds.width-40)),y:.random(in:40...(self.bounds.height-40)))
                if let old=self.previous,hypot(old.x-p.x,old.y-p.y)<90 {continue}
                break
            }
            self.target=p;self.previous=p;self.scanTime=0
            self.display();self.t0=timeNow()
            if trial.auto {self.tick(g)}
            DispatchQueue.main.asyncAfter(deadline:.now()+3){[weak self] in
                guard let self,self.gen==g else{return}
                self.record(false)
            }
        }
    }
    private func tick(_ g:Int){
        DispatchQueue.main.asyncAfter(deadline:.now()+1/60.0){[weak self] in
            guard let self,g==self.gen,let window=self.window else{return}
            let start=timeNow()
            guard let rep=self.bitmapImageRepForCachingDisplay(in:self.bounds) else{self.tick(g);return}
            self.cacheDisplay(in:self.bounds,to:rep)
            guard let image=rep.cgImage,let q=Tracker.locate(image) else{self.tick(g);return}
            self.scanTime=(timeNow()-start)*1000
            let point=self.convert(CGPoint(x:q.x*self.bounds.width,y:q.y*self.bounds.height),to:nil)
            // Only deliver an event to the local test window.
            for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                if let event=NSEvent.mouseEvent(with:kind,location:point,modifierFlags:[],timestamp:timeNow(),windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1) {window.sendEvent(event)}
            }
        }
    }
    override func mouseDown(with event:NSEvent){
        guard let target else{return}
        let p=convert(event.locationInWindow,from:nil)
        record(hypot(target.x-p.x,target.y-p.y)<=15)
    }
    private func record(_ hit:Bool){
        guard let trial,trial.running,let p=target else{return}
        let ms=(timeNow()-t0)*1000
        trace.append(p);target=nil;needsDisplay=true
        trial.rows.append(ResultRow(id:trial.rows.count+1,delay:ms,scan:scanTime,hit:hit))
        if trial.rows.count>=trial.total{trial.end()} else{
            trial.message="\(hit ? "命中":"未命中")  ·  \(trial.rows.count) / \(trial.total)"
            cycle()
        }
    }
}
struct FieldBoard:NSViewRepresentable {
    @ObservedObject var trial:Trial
    func makeNSView(context:Context)->Board {let b=Board();b.trial=trial;trial.board=b;return b}
    func updateNSView(_ view:Board,context:Context){}
}
