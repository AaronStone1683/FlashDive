import AppKit
import ScreenCaptureKit

/// The crop is a short-lived view of a single pinned window frame. No additional
/// screen permission, desktop capture, OS zoom or input authority is involved.
struct ZoomRegion {
    let pixels:CGRect
    let unit:CGRect

    init?(_ request:DiveAction,image:CGImage) {
        let a=request.args.compactMap(Int.init)
        guard request.verb == .zoom,a.count==4 else{return nil}
        // Round outwards in physical pixels before deriving either transform.
        let x=a[0]*image.width/1000,y=a[1]*image.height/1000
        let endX=(a[2]*image.width+999)/1000,endY=(a[3]*image.height+999)/1000
        guard endX-x>=16,endY-y>=16 else{return nil}
        pixels=CGRect(x:x,y:y,width:endX-x,height:endY-y)
        unit=CGRect(x:pixels.minX/CGFloat(image.width),y:pixels.minY/CGFloat(image.height),
                    width:pixels.width/CGFloat(image.width),height:pixels.height/CGFloat(image.height))
    }
    func bounds(in rect:CGRect)->CGRect {
        CGRect(x:rect.minX+unit.minX*rect.width,y:rect.minY+unit.minY*rect.height,
               width:unit.width*rect.width,height:unit.height*rect.height)
    }
    func mapPoint(_ x:Int,_ y:Int)->(Int,Int) {
        (Int((unit.minX*1000+CGFloat(x)*unit.width).rounded()),
         Int((unit.minY*1000+CGFloat(y)*unit.height).rounded()))
    }

    // The live feed caps the longer edge at 1800. On larger Retina windows
    // request one sharper image pinned to the same PID, window and layer.
    // Using exactly twice the feed dimensions keeps the pixel edges aligned.
    @MainActor func detailFrame(_ state:DiveObservation)async throws->CGImage? {
        let image=state.shot.image
        let width=image.width,height=image.height
        guard max(width,height)>=1799,max(width,height)<=1800,
              max(pixels.width,pixels.height)<1120 else{return nil}
        let content=try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        try Task.checkCancellation()
        guard let w=content.windows.first(where:{$0.windowID==state.surface.id}),
              w.owningApplication?.processID==state.surface.pid,Int(w.windowLayer)==state.surface.layer,
              state.surface.matches(w.frame) else{throw VisualMiss.changed}
        let filter=SCContentFilter(desktopIndependentWindow:w)
        guard CGFloat(filter.pointPixelScale)*w.frame.width>CGFloat(width)*1.12 else{return nil}
        let cfg=SCStreamConfiguration()
        cfg.width=2*width;cfg.height=2*height
        cfg.showsCursor=false;cfg.ignoreShadowsSingleWindow=true;cfg.includeChildWindows=false
        cfg.pixelFormat=kCVPixelFormatType_32BGRA
        return try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:cfg)
    }
    private func scaled(_ image:CGImage,width:Int,height:Int)->CGImage? {
        guard let c=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else {return nil}
        c.interpolationQuality = .high
        c.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
        return c.makeImage()
    }
    func render(_ image:CGImage,detail:CGImage?=nil)throws->CGImage {
        var source=image,cropRect=pixels
        if let detail {
            guard detail.width==image.width*2,detail.height==image.height*2,
                  let check=scaled(detail,width:image.width,height:image.height),
                  !regionChanged(image,check,unit),
                  !regionChanged(image,check,CGRect(x:0,y:0,width:1,height:1)) else{throw VisualMiss.pixels}
            source=detail;cropRect=pixels.applying(CGAffineTransform(scaleX:2,y:2))
        }
        guard let crop=source.cropping(to:cropRect) else{throw VisualMiss.changed}
        let scale=min(4,1120/max(cropRect.width,cropRect.height))
        if scale>=1,scale<=1.01 {return crop}
        let width=Int((cropRect.width*scale).rounded()),height=Int((cropRect.height*scale).rounded())
        return scaled(crop,width:width,height:height) ?? crop
    }
}

@MainActor final class ZoomQueue {
    private var pending:(surface:DiveSurface,image:CGImage,region:ZoomRegion)?
    private var remaining=3
    var available:Bool {remaining>0 && pending==nil}
    func discard(){pending=nil}
    func enqueue(_ action:DiveAction,state:DiveObservation)->Bool {
        guard available,let region=ZoomRegion(action,image:state.shot.image) else{return false}
        pending=(state.surface,state.shot.image,region)
        remaining-=1
        return true
    }
    func take(_ state:DiveObservation)async throws->ZoomLens? {
        guard let pending else{return nil}
        discard()
        let source=state.shot.image
        guard state.surface==pending.surface else{return nil}
        if source !== pending.image {
            guard !regionChanged(pending.image,source,pending.region.unit),
                  !regionChanged(pending.image,source,CGRect(x:0,y:0,width:1,height:1)) else{return nil}
        }
        try Task.checkCancellation()
        let sharper:CGImage?
        do {sharper=try await pending.region.detailFrame(state)}
        catch let miss as VisualMiss {throw miss}
        catch {sharper=nil} // Optional one-shot API unavailable. Use the pinned feed.
        try Task.checkCancellation()
        let detail=try pending.region.render(source,detail:sharper)
        let words=(try? await recognize(detail)) ?? []
        try Task.checkCancellation()
        return try ZoomLens(state:state,region:pending.region,detail:detail,words:words)
    }
}

struct ZoomLens {
    static let offer="""

    仅在小图标、密集文字或相似目标难以区分时，可单独输出 zoom,左,上,右,下 请求局部特写，不产生输入。窗口坐标0到1000，每边跨度至少40，面积不超过全图65%，包含少量周围线索。能直接看清时跳过此步。
    """
    private let surface:DiveSurface,source:CGImage,region:ZoomRegion
    private let size:[Int]
    private let allWords:[Word]
    let lines:InkLines
    let jpeg:Data
    var rect:CGRect {region.bounds(in:surface.rect)}

    init(state:DiveObservation,region:ZoomRegion,detail:CGImage,words:[Word])throws {
        surface=state.surface;source=state.shot.image;self.region=region
        size=[detail.width,detail.height]
        allWords=words
        lines=InkLines(words)
        guard let data=NSBitmapImageRep(cgImage:detail).representation(using:.jpeg,properties:[.compressionFactor:0.95]) else{
            throw Problem("Could not encode the detail view.")
        }
        jpeg=data
    }
    func instructions(readOnly:Bool)->String {
        let mode=readOnly ? "只允许图层标记或 confirm，优先用局部 inkLines 的 @编号。":
            "只允许局部点击、移动、滚动、拖动或本来获准的图层标记。click,@文字 仅在特写中唯一匹配时有效。不确定或需要其他动作时输出 screenshot 返回整窗。"
        return "\n当前截图是一次性局部特写。左上0,0，右下1000,1000，坐标和 inkLines 编号仅以本图为准，客户端负责映射。history 坐标属于全窗。不要再次 zoom。"+mode
    }
    func payload(_ full:String)throws->String {
        guard var fields=try JSONSerialization.jsonObject(with:Data(full.utf8)) as? Ark.Object else{throw VisualMiss.changed}
        // Never carry full-window IDs or positions into the detail view.
        for key in ["landmarks","sourceLines","lastPointer","inkLines","userInk","selectedArea"] {fields[key]=nil}
        fields["imageSize"]=size
        fields["view"]="detail"
        if !lines.words.isEmpty {fields["inkLines"]=lines.fields}
        return String(decoding:try JSONSerialization.data(withJSONObject:fields,options:.sortedKeys),as:UTF8.self)
    }
    func validate(_ state:DiveObservation,latest:CGImage?)throws {
        guard state.surface==surface,state.shot.image===source else{throw VisualMiss.changed}
        if let latest,latest !== source,regionChanged(source,latest,region.unit){throw VisualMiss.pixels}
    }

    /// Resolve labels only within the crop. Return ordinary full-window
    /// actions so all normal hover, occlusion and dispatch checks still run.
    static func resolve(_ action:DiveAction,in lens:ZoomLens?)throws->DiveAction? {
        guard let lens else{return action}
        switch action.verb {
        case .blocked,.confirm,.screenshot:return action
        case .click,.drag,.move,.scroll,.canvas:break
        default:return nil
        }
        var local=action
        if action.verb == .click,action.args.count==1 {
            let label=String(action.args[0].dropFirst())
            // The display table is capped. Also test uniqueness against
            // omitted OCR rows so truncation never turns two hits into one.
            guard let target=try DiveAction.locate(label,in:lens.lines.words),
                  try DiveAction.locate(label,in:lens.allWords)==target else{return nil}
            local=target
        }
        var args=local.args
        for i in stride(from:0,to:local.verb == .drag ? 4:2,by:2) {
            guard let x=Int(args[i]),let y=Int(args[i+1]) else{return nil}
            let (wx,wy)=lens.region.mapPoint(x,y)
            args[i]=String(wx);args[i+1]=String(wy)
        }
        return try DiveAction(([local.verb.rawValue]+args).joined(separator:","),goal:"")
    }
}
