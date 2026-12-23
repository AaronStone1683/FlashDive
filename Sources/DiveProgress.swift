import AppKit

/// Per DiveLoop. Only a committed action can start an observation interval.
@MainActor struct DiveProgress {
    private enum Focus {
        case input(CGRect?), web, other
        var isInput:Bool {if case .input=self {return true};return false}

        @MainActor static func read(_ app:NSRunningApplication)->Self? {
            guard let element=DesktopAX(app).focused else{return nil}
            AXUIElementSetMessagingTimeout(element,0.1)
            switch DesktopAX.string(element,"AXRole") {
            case "":return nil
            case "AXWebArea":return .web
            case "AXTextField","AXSearchField","AXComboBox","AXSecureTextField","AXTextArea":
                var origin=CGPoint.zero,size=CGSize.zero
                guard let p=DesktopAX.get(element,"AXPosition"),let s=DesktopAX.get(element,"AXSize"),
                      CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID(),
                      AXValueGetValue(p as! AXValue,.cgPoint,&origin),AXValueGetValue(s as! AXValue,.cgSize,&size),
                      size.width>0,size.height>0 else{return .input(nil)}
                return .input(CGRect(origin:origin,size:size))
            default:return .other
            }
        }
    }

    private struct Frame {
        let surface:DiveSurface,serial:Int,imageID:ObjectIdentifier,focus:Focus?
        init(_ state:DiveObservation,_ focus:Focus?) {
            surface=state.surface;serial=state.shot.serial;imageID=ObjectIdentifier(state.shot.image);self.focus=focus
        }
        func matches(_ state:DiveObservation)->Bool {
            surface==state.surface && serial==state.shot.serial && imageID==ObjectIdentifier(state.shot.image)
        }
    }

    // Closed allowlist: new verbs/shortcuts, submit, space and edits never earn
    // a repeat from pixel changes. Do not retain the action or its literal text.
    private enum Kind:Equatable {
        case click,move,arrow(String),escape,scroll(Bool),tab,location,find,space,insert(Int),strict(Int)
        init(_ action:DiveAction) {
            switch (action.verb,action.args.first ?? "") {
            case (.click,_) where action.args.count>=2:self = .click
            case (.move,_):self = .move
            case (.scroll,_):self = .scroll(action.args[2].hasPrefix("-"))
            case (.press,"space"):self = .space
            case (.press,"esc"):self = .escape
            case (.press,"tab"):self = .tab
            case (.press,let key) where ["left","right","up","down"].contains(key):
                self = .arrow(key)
            case (.hotkey,"cmd+l"):self = .location
            case (.hotkey,"cmd+f"):self = .find
            case (.type,let text),(.paste,let text):self = .insert(text.hashValue)
            default:self = .strict(action.row.hashValue)
            }
        }
    }

    private var observed:Frame?
    private var pending:(before:Frame,image:CGImage,point:CGPoint?)?
    // Preserve the first pre-dispatch image until the next planner observation.
    // The ordinary pending receipt remains scoped to the LAST step for safety.
    private var sequence:(first:Frame,image:CGImage,stamp:Double,sent:Int)?
    private var click:(surface:DiveSurface,point:CGPoint,button:String,unchanged:Bool)?
    private var last:Kind?,decoration:Kind?
    private var progress=false

    init() {}

    private static let unit=CGRect(x:0,y:0,width:1,height:1)
    private static func button(_ action:DiveAction)->String {
        action.args.count==3 ? action.args[2]:"left"
    }

    private static func point(_ action:DiveAction)->CGPoint? {
        guard action.args.count>=2,let x=Double(action.args[0]),let y=Double(action.args[1]) else{return nil}
        return CGPoint(x:x/1000,y:y/1000)
    }

    // A caret, title-bar timer or an unrelated sidebar is not scroll/game
    // progress. Sample multiple patches so a small board needn't fill the window.
    private static func motion(_ a:CGImage,_ b:CGImage,near point:CGPoint?)->Bool {
        var changed=0
        for y in 0..<4 {
            for x in 0..<4 {
                let tile=CGRect(x:0.06+CGFloat(x)*0.22,y:0.10+CGFloat(y)*0.21,width:0.22,height:0.21)
                if let point,!tile.insetBy(dx:-0.14,dy:-0.17).contains(point){continue}
                if regionChanged(a,b,tile) {changed+=1;if changed>=2 {return true}}
            }
        }
        return false
    }

    // A wheel event over a static sidebar can scroll the document in the middle.
    // Require broad motion across vertical bands; never use this for clicks or typing.
    private static func documentMoved(_ a:CGImage,_ b:CGImage)->Bool {
        var bands=0
        for y in 0..<4 {
            let band=CGRect(x:0.22,y:0.15+CGFloat(y)*0.20,width:0.40,height:0.20)
            if regionChanged(a,b,band) {bands+=1}
        }
        return bands>=2
    }

    // Feedback only. A small local change can be invisible in the 32x16
    // whole-window safety comparison. One pair of thumbnails per group, never
    // extra screenshots or intermediate planner calls. No outcome inference.
    private static func localChange(_ a:CGImage,_ b:CGImage)->Bool? {
        let w=160,h=96
        func sample(_ image:CGImage)->[UInt8]? {
            var pixels=[UInt8](repeating:0,count:w*h*4)
            let ok=pixels.withUnsafeMutableBytes { raw -> Bool in
                guard let c=CGContext(data:raw.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
                c.interpolationQuality = .medium
                c.draw(image,in:CGRect(x:0,y:0,width:w,height:h));return true
            }
            return ok ? pixels:nil
        }
        guard let x=sample(a),let y=sample(b) else{return nil}
        var tiles=[Int](repeating:0,count:(w/16)*(h/16))
        for pixel in 0..<(w*h) {
            let i=pixel*4
            guard abs(Int(x[i])-Int(y[i]))>30 || abs(Int(x[i+1])-Int(y[i+1]))>30 || abs(Int(x[i+2])-Int(y[i+2]))>30 else{continue}
            let tile=(pixel/w/16)*(w/16)+(pixel%w)/16
            tiles[tile]+=1
            if tiles[tile]>=10 {return true}
        }
        return false
    }

    private func sequenceFeedback(_ state:DiveObservation)->String? {
        guard let sequence else{return nil}
        let shot=state.shot,lead="本组已派发 \(sequence.sent) 步。"
        guard sequence.first.surface==state.surface,sequence.image.width==shot.image.width,
              sequence.image.height==shot.image.height,shot.image !== sequence.image,
              shot.stamp.isFinite,sequence.stamp.isFinite,shot.stamp>sequence.stamp,
              let changed=Self.localChange(sequence.image,shot.image) else{
            return lead+"没有可比较的新帧，请核实当前画面，勿重放整组。"
        }
        return lead+(changed ? "整组前后有局部画面变化，不代表每步都生效。请按当前画面核实结果。":"整组前后未见明显变化，不能断定输入失败。请核实目标、焦点及操作边界。")
    }

    mutating func observe(_ state:DiveObservation,app:NSRunningApplication)->String {
        let focus=app.processIdentifier==state.surface.pid ? Focus.read(app):nil
        return observe(state,focus:focus)
    }

    private mutating func observe(_ state:DiveObservation,focus:Focus?)->String {
        let now=Frame(state,focus),image=state.shot.image
        progress=false
        if click?.surface != now.surface {click=nil}
        defer {observed=now;pending=nil;sequence=nil}
        guard let old=pending else {
            if observed?.matches(state) != true {click?.unchanged=false}
            return observed==nil ? "初始观察。":"未派发新动作，请核对当前画面。"
        }
        let before=old.before,window=before.surface.id != now.surface.id
        let sameApp=before.surface.pid==now.surface.pid
        let comparable=before.surface==now.surface && old.image.width==image.width && old.image.height==image.height
        let fresh=comparable && now.serial>before.serial && old.image !== image
        let focusChanged=before.focus != nil && focus != nil && before.focus?.isInput != focus?.isInput
        let dispatched=decoration ?? last
        switch dispatched {
        case .scroll:
            progress=fresh && (Self.motion(old.image,image,near:old.point) || Self.documentMoved(old.image,image))
        case .arrow,.escape:
            progress=(dispatched == .escape && sameApp && window) || (fresh && Self.motion(old.image,image,near:old.point))
        case .location:
            // Feedback only: a page regained keyboard focus rather than merely
            // repainting the address field. This never gates a navigation retry.
            if case .web?=focus,sameApp,now.surface.layer==0 {
                progress=window || (comparable && focusChanged)
            }
        default:break
        }
        if let target=click,target.unchanged,comparable {
            let patch=CGRect(x:target.point.x-0.06,y:target.point.y-0.04,width:0.12,height:0.08)
            click?.unchanged = !regionChanged(old.image,image,patch.intersection(Self.unit))
        }
        if !sameApp || window {return "目标窗口已切换，请核对新画面。"}
        if focus?.isInput==true && (dispatched == .click || dispatched == .location || focusChanged) {
            return "当前有输入框聚焦，请核对目标；需要时可重新定位或调整选区。"
        }
        if focusChanged {return "输入焦点已变化，请核对下一步。"}
        guard comparable else{return "窗口布局已变化，请重新定位。"}
        if let feedback=sequenceFeedback(state) {return feedback}
        if dispatched == .click,click?.unchanged==false {return "点击区域已变化，请核对当前目标。"}
        if progress || (fresh && regionChanged(old.image,image,Self.unit)) {return "画面已变化，请核实上一步结果。"}
        return "未观察到明确变化，请根据任务决定重试、等待或更换方法。"
    }

    private func repeatClick(_ action:DiveAction,_ state:DiveObservation)->String? {
        guard let old=click,old.surface==state.surface,old.button==Self.button(action),
              let point=Self.point(action) else{return nil}
        let rect=state.rect
        func screen(_ p:CGPoint)->CGPoint {CGPoint(x:rect.minX+p.x*rect.width,y:rect.minY+p.y*rect.height)}
        let a=screen(old.point),b=screen(point)
        if observed?.matches(state)==true,case .input(let box?)?=observed?.focus,box.height<=72 {
            // AX bounds are global logical points, not screenshot pixels. A
            // large editor is not a single search target. Respect field edges.
            if box.contains(a) != box.contains(b) {return nil}
            if box.contains(a) {return "该输入框已聚焦，勿在框内反复点击。请核对后输入或选择其他目标。"}
        }
        if old.unchanged,abs(a.x-b.x)<=min(40,rect.width*0.06),abs(a.y-b.y)<=min(10,rect.height*0.02) {
            return "上次点击区域没有变化，请勿换个相近坐标重复点击。"
        }
        return nil
    }

    func rejection(_ action:DiveAction,state:DiveObservation,verifiedReadOnly:Bool=false,renewed:ControlDecision.Kind?=nil)->String? {
        // The caller separately verified an actual browser navigation/focus
        // target or a search edit/submit receipt. Pixel heuristics don't veto it.
        if verifiedReadOnly {return nil}
        let kind=Kind(action)
        // The evidence is scoped to this planner observation, never to a
        // checkpoint between keys or to a generic action with the same text.
        if observed?.matches(state)==true,
           (kind == .space && renewed == .space) || (kind == .click && renewed == .adjustment) {return nil}
        if kind == .click {return repeatClick(action,state)}
        guard kind==last || kind==decoration else{return nil}
        switch kind {
        // Navigation, pointer motion and focus are reversible. The model sees lastEffect and decides.
        case .arrow,.escape,.scroll,.tab,.location,.find,.move:return nil
        case .space:return "上次已按空格。尚未通过新的画面和同一直接控制焦点核验，未再次按下。请核实当前控件，勿盲目点击。"
        default:break
        }
        return "该动作已派发，禁止重复执行，请核对结果。"
    }

    mutating func committed(_ action:DiveAction,state:DiveObservation,app:NSRunningApplication,inChunk:Bool=false) {
        // Dispatch may already have changed the live focus or even the app.
        // Only use the pre-dispatch sample associated with this exact frame.
        commit(action,state,inChunk:inChunk)
    }

    private mutating func commit(_ action:DiveAction,_ state:DiveObservation,inChunk:Bool=false) {
        let kind=Kind(action),point=Self.point(action)
        let before=observed.flatMap{$0.matches(state) ? $0:nil} ?? Frame(state,nil)
        if inChunk {
            if sequence==nil {sequence=(before,state.shot.image,state.shot.stamp,0)}
            sequence?.sent+=1
        }else{sequence=nil}
        pending=(before,state.shot.image,action.verb == .scroll ? point:nil)
        progress=false
        if action.verb == .move || action.verb == .canvas {decoration=kind;return}
        decoration=nil
        last=kind
        click=kind == .click ? point.map{(state.surface,$0,Self.button(action),true)}:nil
    }

    /// Synthetic pixels, window metadata and focus only. No live AX or input.
    static func verify()throws {
        let bad=Problem("视觉进展判断检查失败。")
        func frame(_ n:Int,shade:CGFloat=0,window:CGWindowID=11,patch:CGRect?=nil)throws->DiveObservation {
            let bounds:[String:CGFloat]=["X":100,"Y":200,"Width":1000,"Height":800]
            let row:[String:Any]=[kCGWindowOwnerPID as String:pid_t(7),kCGWindowNumber as String:window,
                kCGWindowLayer as String:0,kCGWindowBounds as String:bounds]
            guard let surface=DiveSurface(row),let c=CGContext(data:nil,width:256,height:160,bitsPerComponent:8,
                bytesPerRow:256,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{throw bad}
            c.setFillColor(gray:0,alpha:1);c.fill(CGRect(x:0,y:0,width:256,height:160))
            c.setFillColor(gray:shade,alpha:1);c.fill(patch ?? CGRect(x:84,y:40,width:88,height:80))
            guard let image=c.makeImage() else{throw bad}
            return DiveObservation(surface:surface,shot:Shot(image:image,serial:n,stamp:Double(n)),image:Data())
        }
        func action(_ row:String)throws->DiveAction {try DiveAction(row,goal:"fixture")}
        let first=try frame(1),still=try frame(2),board=try frame(2,shade:1),child=try frame(2,window:12)
        // Only the first step changed a small patch; the second made no visible
        // difference. Whole-window and last-step-only comparisons both miss it.
        let patch=CGRect(x:120,y:68,width:14,height:12)
        let middle=try frame(2,shade:1,patch:patch),end=try frame(3,shade:1,patch:patch)
        guard !regionChanged(first.shot.image,end.shot.image,Self.unit) else{throw bad}
        let arrow=try action("press,right"),space=try action("press,space")
        var group=Self()
        _=group.observe(first,focus:.web);group.commit(arrow,first,inChunk:true);group.commit(space,middle,inChunk:true)
        let change=group.observe(end,focus:.web)
        guard change.contains("派发 2 步"),change.contains("局部画面变化"),group.rejection(space,state:end) != nil else{throw bad}
        // Reproduce a chunk ending in Space followed by an independent Space.
        // New pixels alone still fail. The AX identity match is simulated here;
        // the live path binds and validates the actual target on each decision.
        let prior=ControlDecision(frame:7,surfaceRevision:2,receipt:VisualReceipt(middle,space,at:2.5))
        let key=ControlDecision.Kind(space,spaceAllowed:true)
        func proof(_ state:DiveObservation,frame:Int=8,windowRevision:Int=2,same:Bool=true)->ControlDecision.Kind? {
            try? prior.renewed(space,kind:key,state:state,frame:frame,surfaceRevision:windowRevision,sameTarget:same)
        }
        guard key == .space,proof(end) == .space,group.rejection(space,state:end,renewed:proof(end))==nil,
              group.rejection(space,state:middle,renewed:proof(end)) != nil,
              group.rejection(space,state:end,renewed:.adjustment) != nil,
              proof(end,frame:7)==nil,proof(end,frame:6)==nil,proof(end,windowRevision:3)==nil,
              proof(end,same:false)==nil,proof(try frame(4,window:12))==nil,proof(middle)==nil,
              ControlDecision.Kind(space,spaceAllowed:false)==nil,
              (try? prior.renewed(space,kind:nil,state:end,frame:8,surfaceRevision:2,sameTarget:true))==nil,
              !group.observe(end,focus:.web).contains("本组") else{throw bad}
        for stamp in [Double.nan,Double.infinity,2.49,2.5] {
            let stale=DiveObservation(surface:end.surface,shot:Shot(image:end.shot.image,serial:99,stamp:stamp),image:Data())
            guard proof(stale)==nil else{throw bad}
        }
        // A new displayed frame may be pixel-identical and serials reset when a
        // stream restarts. Neither situation is a replay of a previous decision.
        group.commit(space,end)
        let again=DiveObservation(surface:end.surface,shot:Shot(image:end.shot.image,serial:1,stamp:4),image:Data())
        _=group.observe(again,focus:.web)
        let single=ControlDecision(frame:8,surfaceRevision:2,receipt:VisualReceipt(end,space,at:3.5))
        let againKey=try single.renewed(space,kind:key,state:again,frame:9,surfaceRevision:2,sameTarget:true)
        guard againKey == .space,group.rejection(space,state:again,renewed:againKey)==nil else{throw bad}
        group.commit(arrow,first,inChunk:true)
        guard group.observe(still,focus:.web).contains("未见明显变化") else{throw bad}
        group.commit(arrow,end,inChunk:true)
        guard group.observe(end,focus:.web).contains("没有可比较的新帧") else{throw bad}
        group.commit(arrow,first,inChunk:true)
        guard group.observe(child,focus:.web).contains("切换") else{throw bad}
        let field=Focus.input(CGRect(x:280,y:266,width:320,height:28))
        let hit=try action("click,200,100"),near=try action("click,225,104"),far=try action("click,450,100")
        var p=Self()
        _=p.observe(first,focus:field);p.commit(hit,first)
        let feedback=p.observe(board,focus:field)
        guard feedback.contains("聚焦"),p.rejection(far,state:board) != nil,
              p.rejection(far,state:board,verifiedReadOnly:true)==nil,
              p.rejection(try action("click,170,100"),state:board)==nil,
              p.rejection(try action("click,200,145"),state:board)==nil else{throw bad}
        p.commit(hit,first);_=p.observe(child,focus:field)
        guard p.rejection(near,state:child)==nil else{throw bad}
        p.commit(hit,first);_=p.observe(still,focus:nil)
        let previous=ControlDecision(frame:1,surfaceRevision:0,receipt:VisualReceipt(first,hit,at:1.5))
        let adjustment=ControlDecision.Kind(hit,spaceAllowed:false)
        let verified=try previous.renewed(hit,kind:adjustment,state:still,frame:2,surfaceRevision:0,sameTarget:true)
        guard verified == .adjustment,p.rejection(hit,state:still,renewed:verified)==nil,
              (try? previous.renewed(near,kind:adjustment,state:still,frame:2,surfaceRevision:0,sameTarget:true))==nil,
              (try? previous.renewed(hit,kind:adjustment,state:still,frame:2,surfaceRevision:0,sameTarget:false))==nil,
              p.rejection(near,state:still) != nil,p.rejection(far,state:still)==nil,
              p.rejection(try action("click,225,104,left"),state:still) != nil,
              p.rejection(try action("click,225,104,right"),state:still)==nil else{throw bad}
        let replaced=try frame(2,shade:1,patch:CGRect(x:35,y:132,width:40,height:22))
        p.commit(hit,first);_=p.observe(replaced,focus:nil)
        guard p.rejection(near,state:replaced)==nil else{throw bad}
        let remoteCanvas=try frame(2,shade:1,patch:CGRect(x:120,y:20,width:100,height:100))
        p.commit(hit,first);_=p.observe(remoteCanvas,focus:nil)
        guard p.rejection(near,state:remoteCanvas) != nil,
              p.rejection(near,state:remoteCanvas,verifiedReadOnly:true)==nil else{throw bad}
        _=p.observe(first,focus:.other);p.commit(hit,first);_=p.observe(replaced,focus:field)
        guard p.rejection(far,state:replaced) != nil else{throw bad}

        for row in ["press,up","press,down","press,left","press,right","press,esc","scroll,500,500,3"] {
            let step=try action(row)
            var active=Self(),stuck=Self()
            for i in 0...5 {
                let next=try frame(i+1,shade:CGFloat(i)/5)
                _=active.observe(next,focus:nil)
                guard active.rejection(step,state:next)==nil else{throw bad}
                active.commit(step,next)
                if i<=3 {
                    let noise=try frame(i+1,shade:CGFloat(i)/5,patch:CGRect(x:20,y:110,width:20,height:20))
                    _=stuck.observe(noise,focus:nil)
                    guard stuck.rejection(step,state:noise)==nil else{throw bad}
                    stuck.commit(step,noise)
                }
            }
            _=active.observe(first,focus:nil)
            guard active.rejection(step,state:first)==nil else{throw bad}
        }
        // Real-world geometry: scroll at 76% across; only the article column moves.
        var timeline=Self()
        let wheel=try action("scroll,760,820,5")
        for i in 0...6 {
            let shot=try frame(i+1,shade:CGFloat(i%2),patch:CGRect(x:64,y:36,width:62,height:105))
            _=timeline.observe(shot,focus:.web)
            guard timeline.rejection(wheel,state:shot)==nil else{throw bad}
            timeline.commit(wheel,shot)
        }
        let unchanged=try frame(8)
        let unchangedFeedback=timeline.observe(unchanged,focus:.web)
        guard timeline.rejection(wheel,state:unchanged)==nil,
              unchangedFeedback.contains("未观察到") else{throw bad}
        // Navigation may repeat on a truly unchanged frame, well beyond the
        // old three-action cutoff. The task budget, not this heuristic, bounds it.
        for row in ["move,431,410","scroll,760,820,5","scroll,760,820,-5","press,up","press,down",
                    "press,left","press,right","press,esc","press,tab","hotkey,cmd+l","hotkey,cmd+f"] {
            let step=try action(row)
            var repeated=Self()
            for i in 1...100 {
                let next=try frame(i)
                _=repeated.observe(next,focus:.web)
                guard repeated.rejection(step,state:next)==nil else{throw bad}
                repeated.commit(step,next)
            }
        }
        var sheets=Self()
        let escape=try action("press,esc")
        for id in 1...5 {
            let next=try frame(1,window:CGWindowID(id))
            _=sheets.observe(next,focus:nil)
            guard sheets.rejection(escape,state:next)==nil else{throw bad}
            sheets.commit(escape,next)
        }
        for row in ["press,enter","press,space","hotkey,cmd+s","hotkey,cmd+t","hotkey,cmd+n",
                    "hotkey,cmd+shift+n","type,fixture","paste,fixture","click,@发送","click,@删除",
                    "drag,200,200,400,400","space_left"] {
            let step=try action(row)
            var risk=Self()
            _=risk.observe(first,focus:field);risk.commit(step,first)
            let result=risk.observe(board,focus:.web)
            if row != "press,space" {
                guard ControlDecision.Kind(step,spaceAllowed:true)==nil,
                      risk.rejection(step,state:board,renewed:.space) != nil,
                      risk.rejection(step,state:board,renewed:.adjustment) != nil else{throw bad}
            }
            guard !result.contains("fixture"),let refusal=risk.rejection(step,state:board),
                  !refusal.isEmpty,!refusal.contains("fixture") else{throw bad}
            risk.commit(try action("move,100,100"),board);_=risk.observe(child,focus:.web)
            guard risk.rejection(step,state:child) != nil else{throw bad}
        }
        let location=try action("hotkey,cmd+l")
        var address=Self()
        _=address.observe(first,focus:.web);address.commit(location,first)
        _=address.observe(board,focus:.web)
        guard address.rejection(location,state:board)==nil else{throw bad}
        address=Self();_=address.observe(first,focus:.web);address.commit(location,first)
        _=address.observe(board,focus:field)
        guard address.rejection(location,state:board)==nil else{throw bad}
        address=Self();_=address.observe(first,focus:field);address.commit(location,first)
        _=address.observe(still,focus:.web)
        guard address.rejection(location,state:still)==nil,address.rejection(location,state:first)==nil else{throw bad}
        address.commit(location,still);_=address.observe(child,focus:.web)
        guard address.rejection(location,state:child)==nil else{throw bad}
    }
}
