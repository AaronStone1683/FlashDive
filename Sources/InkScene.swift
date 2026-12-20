import AppKit

/// IDs are meaningful only in the observation that produced this table.
/// Never use an OCR line as an input action, selector or persistent memory.
struct InkLines {
    let words:[Word]
    init(_ candidates:[Word]) {
        let unit=CGRect(x:0,y:0,width:1,height:1)
        let sorted=candidates.filter {
            !$0.text.clean.isEmpty && !TaskMemory.sensitive($0.text) &&
            unit.contains($0.box) && $0.box.width>0 && $0.box.height>0
        }.sorted {
            $0.box.minY == $1.box.minY ? $0.box.minX<$1.box.minX : $0.box.minY<$1.box.minY
        }
        words=Array(sorted.prefix(120))
    }
    var fields:[[Any]] {
        words.enumerated().map { index,w in
            let box=w.box
            return [index+1,String(w.text.prefix(70)),Int(box.minX*1000),Int(box.minY*1000),Int(box.maxX*1000),Int(box.maxY*1000)]
        }
    }
    func target(_ id:Int,in rect:CGRect)throws->CGRect {
        guard id>0,id<=words.count else{throw InkCommand.bad}
        let b=words[id-1].box
        return CGRect(x:rect.minX+b.minX*rect.width,y:rect.maxY-b.maxY*rect.height,width:b.width*rect.width,height:b.height*rect.height)
    }
}

/// Prepare the complete read-only scene before revealing the first stroke.
/// A malformed tail, a stale line ID or a retry must never flash on the desktop.
struct InkScene {
    enum Part {
        case stroke(InkStroke)
        case label(String,InkColor,CGPoint,CGRect?)
        case caption(String)
    }
    let window:CGRect
    var parts=[Part]()
    init(_ commands:[InkCommand],lines:InkLines,rect:CGRect,top:CGFloat)throws {
        window=CGRect(x:rect.minX,y:top-rect.maxY,width:rect.width,height:rect.height)
        var artCount=0
        for cmd in commands {
            switch cmd {
            case .clear:parts.removeAll()
            case let .anchor(tool,color,id):
                let b=try lines.target(id,in:window)
                let a,z:CGPoint
                switch tool {
                case .arrow:
                    let sign:CGFloat=b.midX<window.midX ? 1:-1
                    z=CGPoint(x:sign>0 ? b.maxX+5:b.minX-5,y:b.midY)
                    a=CGPoint(x:min(window.maxX-8,max(window.minX+8,z.x+sign*92)),y:z.y+(z.y<window.midY ? 50:-50))
                case .marker:
                    a=CGPoint(x:b.minX-2,y:b.midY);z=CGPoint(x:b.maxX+2,y:b.midY)
                default:
                    let area=tool == .box ? b.insetBy(dx:-6,dy:-4):b
                    a=area.origin;z=CGPoint(x:area.maxX,y:area.maxY)
                }
                let ink=InkStroke(tool,color,tool == .marker ? min(8,max(2,b.height/5)):3.8,[a,z],encloseTarget:true)
                parts.append(.stroke(ink))
            case let .tag(color,id,text):
                let box=try lines.target(id,in:window)
                let target=box.insetBy(dx:-(box.height/2+7),dy:-7)
                let pin:CGPoint
                if window.maxX-target.maxX>max(118,CGFloat(text.count)*15+55) {
                    pin=CGPoint(x:target.maxX,y:target.midY)
                } else {
                    pin=CGPoint(x:box.midX,y:window.maxY-target.maxY>52 ? target.maxY:target.minY)
                }
                parts.append(.label(text,color,pin,target))
            case let .label(color,x,y,text):
                let p=CGPoint(x:window.minX+window.width*CGFloat(x)/1000,y:window.maxY-window.height*CGFloat(y)/1000)
                parts.append(.label(text,color,p,nil))
            case let .caption(text):parts.append(.caption(text))
            default:
                if case .sketch=cmd {artCount+=1;guard artCount<=8 else{throw InkCommand.bad}}
                parts.append(.stroke(try cmd.stroke(rect:rect,top:top)))
            }
        }
        // Some planners mix an OCR-anchored outline with a coordinate-only
        // label. Protect the actual rendered shape, regardless of row order.
        let outlines=parts.compactMap { part -> CGRect? in
            guard case let .stroke(stroke)=part,[.box,.ellipse].contains(stroke.tool) else{return nil}
            return stroke.path.boundingBoxOfPath
        }
        for i in parts.indices {
            guard case let .label(text,color,p,nil)=parts[i] else{continue}
            let near=outlines.filter{$0.insetBy(dx:-32,dy:-25).contains(p)}
            guard near.count==1,let target=near.first else{continue}
            let margin=max(118,CGFloat(text.count)*15+55)
            let edge:CGPoint
            if window.maxX-target.maxX>margin {
                edge=CGPoint(x:target.maxX,y:target.midY)
            } else if target.minX-window.minX>margin {
                edge=CGPoint(x:target.minX,y:target.midY)
            } else {
                edge=CGPoint(x:target.midX,y:window.maxY-target.maxY>52 ? target.maxY:target.minY)
            }
            parts[i] = .label(text,color,edge,target)
        }
    }
}

extension Session {
    @MainActor func presentScene(_ scene:InkScene,on surface:DiveSurface)throws {
        guard InkRequest.front()==surface else{throw VisualMiss.changed}
        clearGuidance()
        if !scene.parts.isEmpty {observeGuidance(surface)}
        for part in scene.parts {
            if case let .stroke(stroke)=part {inkPad.append(stroke,surface:surface,ttl:12);continue}
            let delay=inkPad.remaining
            let id=UUID()
            let task=Task { @MainActor [weak self] in
                defer{self?.pendingInkText[id]=nil}
                if delay>0 {do{try await Task.sleep(for:.seconds(delay))}catch{return}}
                guard let self,!Task.isCancelled,InkRequest.front()==surface else{return}
                switch part {
                case let .label(text,color,p,target):
                    inkText.avoidance=window?.frame
                    inkText.label(text,at:p,color:color,ttl:12,within:scene.window,avoiding:target)
                    observeGuidance(surface)
                case let .caption(text):try? display(.caption(text),on:surface)
                case .stroke:break
                }
            }
            pendingInkText[id]=task
        }
    }
}
