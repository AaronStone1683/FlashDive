import AppKit

// Synthetic windows only. Small dimensions avoid the Retina snapshot path.
@MainActor struct Runner {
    static func main() {
        Task {
            do {try await verify();print("ZOOM PASS · parser / Retina alignment / local OCR / ink / stale frames / bounded retries");exit(0)}
            catch {print("ZOOM FAIL",error);exit(1)}
        }
        dispatchMain()
    }
    static func frame(_ id:CGWindowID=1,_ scale:Int=1,lit:Bool=true)->DiveObservation {
        let width=1000*scale,height=500*scale
        let c=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray:0,alpha:1))
        c.fill(CGRect(x:0,y:0,width:width,height:height))
        if lit {
            c.setFillColor(CGColor(gray:1,alpha:1))
            c.fill(CGRect(x:150*scale,y:340*scale,width:150*scale,height:50*scale))
        }
        let s=DiveSurface(pid:7,id:id,rect:CGRect(x:-650,y:-35,width:500,height:250),layer:0)
        return DiveObservation(surface:s,shot:Shot(image:c.makeImage()!,serial:2,stamp:0),image:Data())
    }
    static func verify()async throws {
        let bad=Problem("Unexpected crop outcome.")
        let request=try DiveAction("zoom,100,200,500,600",goal:"")
        for row in ["zoom","zoom,100,300,80,500","zoom,0,0,20,80","zoom,0,0,1000,1000",
                    "zoom,-1,0,100,150","zoom,500,300,1001,400","zoom,0.1,0,100,100","blocked,anything"] {
            guard (try? DiveAction(row,goal:""))==nil else{throw bad}
        }
        var stream=PlannerRows(goal:"")
        guard try stream.feed("zo").isEmpty,
              case .line(let action)=try stream.feed("om,100,200,500,600\n").first,action==request,
              (try? stream.feed("click,400,400\n"))==nil else{throw bad}
        let state=frame(),img=state.shot.image
        let area=ZoomRegion(request,image:img)!
        let detail=try area.render(img,detail:frame(1,2).shot.image)
        guard detail.width==1120,detail.height==560,
              (try? area.render(img,detail:frame(1,2,lit:false).shot.image))==nil else{throw bad}
        let pixels=detail.dataProvider!.data! as Data
        guard pixels[120*detail.bytesPerRow+4*280]>240,pixels[440*detail.bytesPerRow+4*280]<10 else{throw bad}
        let word=Word(text:"Active",box:CGRect(x:0.45,y:0.4,width:0.1,height:0.2))
        let lens=try ZoomLens(state:state,region:area,detail:detail,words:[word])
        guard lens.rect==CGRect(x:-600,y:15,width:200,height:100) else{throw bad}
        for (proposal,mapped) in [("click,@Active","click,300,400"),("click,500,500,double","click,300,400,double"),
                                  ("drag,0,0,1000,1000","drag,100,200,500,600"),("scroll,200,100,2","scroll,180,240,2"),
                                  ("move,250,500","move,200,400")] {
            guard try ZoomLens.resolve(DiveAction(proposal,goal:""),in:lens)?.row==mapped else{throw bad}
        }
        for invalid in ["type,example","click,@Unknown","press,enter","hangup","collect,1",request.row] {
            guard try ZoomLens.resolve(DiveAction(invalid,goal:"example"),in:lens)==nil else{throw bad}
        }
        let duplicate=try ZoomLens(state:state,region:area,detail:detail,words:[word,word])
        guard try ZoomLens.resolve(DiveAction("click,@Active",goal:""),in:duplicate)==nil else{throw bad}
        let extra=Word(text:"Extra",box:CGRect(x:0.3,y:0.7,width:0.1,height:0.1))
        let hidden=Word(text:word.text,box:CGRect(x:0.1,y:0.9,width:0.1,height:0.05))
        let dense=try ZoomLens(state:state,region:area,detail:detail,words:[word]+Array(repeating:extra,count:120)+[hidden])
        guard dense.lines.words.count==120,try ZoomLens.resolve(DiveAction("click,@Active",goal:""),in:dense)==nil else{throw bad}
        let payload=try lens.payload(#"{"lastPointer":[9,9],"inkLines":[9],"sourceLines":[9],"landmarks":[9],"goal":"test"}"#)
        let json=try JSONSerialization.jsonObject(with:Data(payload.utf8)) as! Ark.Object
        guard json["imageSize"] as? [Int]==[1120,560],json["goal"] as? String=="test",
              json["lastPointer"]==nil,json["landmarks"]==nil,json["sourceLines"]==nil,
              let lines=json["inkLines"] as? [[Any]],lines.first?[1] as? String=="Active" else{throw bad}
        let scene=try InkScene([.anchor(.ellipse,.blue,1),.tag(.amber,1,"Detail")],lines:lens.lines,rect:lens.rect,top:950,clip:state.rect)
        guard scene.labelBounds.contains(scene.window),case .stroke(let stroke)=scene.parts[0],
              case .label(_,_,_,let box)=scene.parts[1],let box,
              abs(box.midX+500)<0.1,abs(box.midY-885)<0.1,
              abs(stroke.extent.midX-box.midX)<0.1,abs(stroke.extent.midY-box.midY)<0.1 else{throw bad}
        let rows=try InkScene([.path(.box,.blue,[100,150,800,260]),.path(.box,.blue,[100,310,800,420]),
                               .label(.green,400,355,"Second")],lines:InkLines([]),rect:lens.rect,top:950,clip:state.rect)
        guard case .label(_,_,let pin,let protected)=rows.parts[2],let protected,
              abs(pin.y-898.5)<0.1,protected.contains(CGPoint(x:-520,y:899)),rows.labelBounds.contains(pin) else{throw bad}
        try lens.validate(state,latest:frame().shot.image)
        guard (try? lens.validate(frame(2),latest:nil))==nil,
              (try? lens.validate(state,latest:frame(lit:false).shot.image))==nil else{throw bad}
        let queue=ZoomQueue()
        guard queue.enqueue(request,state:state),!queue.enqueue(request,state:state),
              try await queue.take(frame(2))==nil,queue.enqueue(request,state:state),
              try await queue.take(frame(lit:false))==nil,queue.enqueue(request,state:state),
              try await queue.take(state) != nil,try await queue.take(state)==nil,
              !queue.available,!queue.enqueue(request,state:state) else{throw bad}
    }
}
