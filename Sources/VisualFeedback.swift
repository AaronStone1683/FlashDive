import AppKit
import CoreMedia

/// ScreenCaptureKit provides the time the frame was displayed in host ticks.
/// A timestamp taken after JPEG conversion could incorrectly accept a queued frame.
enum CaptureClock {
    static var now:Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    static func displayed(_ ticks:UInt64)->Double {
        CMClockMakeHostTimeFromSystemUnits(ticks).seconds
    }
}

struct VisualReceipt {
    let surface:DiveSurface
    let serial:Int
    let time:Double
    let action:DiveAction
    init(_ state:DiveObservation,_ action:DiveAction,at time:Double=CaptureClock.now) {
        surface=state.surface;serial=state.shot.serial;self.action=action;self.time=time
    }
    var endpoint:CGPoint? {
        guard [.click,.drag,.scroll,.move].contains(action.verb) else{return nil}
        let i=action.verb == .drag ? 2:0
        guard action.args.count>i+1,let x=Double(action.args[i]),let y=Double(action.args[i+1]) else{return nil}
        return CGPoint(x:x,y:y)
    }
}

/// One verified direct-control dispatch. A new decision needs a later planner
/// turn AND a display timestamp after dispatch. Serial numbers may restart on
/// stream replacement. Different pixels alone never grant another action.
struct ControlDecision {
    enum Kind:String {
        case space, adjustment
        init?(_ action:DiveAction,spaceAllowed:Bool) {
            if action.row=="press,space",spaceAllowed {self = .space}
            else if action.verb == .click,action.args.count==2 {self = .adjustment}
            else {return nil}
        }
    }
    let frame:Int, surfaceRevision:Int
    let receipt:VisualReceipt

    enum Denial:String,Error {case notEligible, sameDecision, changedWindow, staleFrame, changedControl}
    func renewed(_ action:DiveAction,kind:Kind?,state:DiveObservation,frame:Int,
                 surfaceRevision:Int,sameTarget:Bool)throws->Kind {
        guard let kind,Kind(action,spaceAllowed:true)==kind,receipt.action==action else{throw Denial.notEligible}
        guard frame>self.frame else{throw Denial.sameDecision}
        guard surfaceRevision==self.surfaceRevision,receipt.surface==state.surface,
              state.surface.layer==0 else{throw Denial.changedWindow}
        guard state.shot.stamp.isFinite,state.shot.stamp>receipt.time else{throw Denial.staleFrame}
        guard sameTarget else{throw Denial.changedControl}
        return kind
    }
}

struct FrameGate {
    enum Decision {case waiting,stable,recapture}
    static func liveIdle(_ idle:Double?,began:Double,now:Double)->Bool {
        guard let idle,idle>=began,idle<=now else{return false}
        return now-idle<=0.25
    }
    let serial:Int,after:Double,limit:Double
    var firstFresh:Double?
    var lastChange:Double?
    mutating func sample(_ shot:Shot,now:Double,changed:Bool)->Decision {
        let fresh=shot.serial>serial && shot.stamp.isFinite && shot.stamp>after
        if fresh {
            if firstFresh==nil {firstFresh=now}
            if changed {lastChange=now}
            if let stableSince=lastChange ?? firstFresh,now-stableSince>=0.065 {return .stable}
        }
        if now>=after+limit {return fresh ? .stable:.recapture}
        return .waiting
    }
}

/// Lines are composited only onto an outbound copy. Pixel validation, OCR and
/// progress detection always use the original, unannotated CGImage.
enum GuideArtwork {
    static func render(_ source:CGImage,point:CGPoint?,selection:CGRect?)->CGImage? {
        guard point != nil || selection != nil else{return source}
        let w=source.width,h=source.height
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
        ctx.draw(source,in:CGRect(x:0,y:0,width:w,height:h))
        ctx.translateBy(x:0,y:CGFloat(h));ctx.scaleBy(x:1,y:-1)
        let sx=CGFloat(w)/1000,sy=CGFloat(h)/1000
        if let selection {
            let box=selection.applying(.init(scaleX:sx,y:sy))
            ctx.setStrokeColor(CGColor(gray:1,alpha:0.95));ctx.setLineWidth(5);ctx.stroke(box)
            ctx.setStrokeColor(CGColor(red:0.03,green:0.48,blue:1,alpha:1));ctx.setLineWidth(3);ctx.stroke(box)
        }
        if let point {
            ctx.translateBy(x:point.x*sx,y:point.y*sy)
            let scale=max(0.8,min(1.5,max(sx,sy)))
            ctx.scaleBy(x:scale,y:scale)
            for outline in [true,false] {
                ctx.setLineWidth(outline ? 4:2)
                ctx.setStrokeColor(outline ? CGColor(gray:1,alpha:0.95):CGColor(red:1,green:0.12,blue:0.08,alpha:1))
                ctx.strokeEllipse(in:CGRect(x:-8,y:-8,width:16,height:16))
                for _ in 0..<4 {
                    ctx.move(to:CGPoint(x:6,y:0));ctx.addLine(to:CGPoint(x:14,y:0))
                    ctx.strokePath();ctx.rotate(by:.pi/2)
                }
            }
        }
        return ctx.makeImage()
    }
}

struct TaskTimings {
    var frames=0,recaptures=0,decisions=0,actions=0
    var capture=0.0,planning=0.0,dispatch=0.0,ocr=0.0
    var label:String {
        func ms(_ value:Double)->String {String(Int((1000*value).rounded()))+" ms"}
        return "Frames \(frames) · refresh \(recaptures) · capture \(ms(capture)) · OCR \(ms(ocr)) · model \(decisions) / \(ms(planning)) · input \(actions) / \(ms(dispatch))"
    }
}
