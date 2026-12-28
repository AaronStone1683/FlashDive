import AppKit

/// One encoded frame per live Feed. The pointer/selection is part of the
/// planner image, but never part of the pixels used for validation.
struct ObservationCache {
    private var last:(shot:Shot,point:CGPoint?,selection:CGRect?,data:Data)?
    private(set) var encodes=0
    mutating func jpeg(_ shot:Shot,point:CGPoint?,reference:AreaReference?)->Data? {
        let selection=reference?.region
        if reference?.ink==nil,let last,last.shot.image===shot.image,last.shot.serial==shot.serial,
           last.point==point,last.selection==selection {return last.data}
        guard let image=GuideArtwork.render(shot.image,point:point,reference:reference),
              let data=NSBitmapImageRep(cgImage:image).representation(using:.jpeg,properties:[.compressionFactor:0.82]) else{return nil}
        encodes+=1
        last=reference?.ink==nil ? (shot,point,selection,data):nil
        return data
    }
}
