import AppKit
import ScreenCaptureKit

/// Only direct requests enter this path. Mentions in a search, a quoted
/// string or a negative instruction must not turn into native close actions.
struct EntryIntent:Equatable {
    enum Kind {case open,close,tab,window,quit}
    let kind:Kind
    let name:String
    static func parse(_ goal:String)->Self? {
        var text=goal.clean.trimmingCharacters(in:CharacterSet(charactersIn:"。！!"))
        text=text.replacingOccurrences(of:#"^(?:(?:然后|接着|再)\s*|then\s+)(?=(?:请帮我|帮我|麻烦你|请|please\s+)?\s*(?:把|关闭|关掉|退出|close\s|quit\s))"#,with:"",options:[.regularExpression,.caseInsensitive])
        text=text.replacingOccurrences(of:#"^(?:请帮我|帮我|麻烦你|请)?\s*把(.+?)(?:关掉|关闭|关了)$"#,with:"关闭$1",options:.regularExpression)
        let options:String.CompareOptions=[.regularExpression,.caseInsensitive]
        guard let verb=text.range(of:#"^(?:请帮我|帮我|麻烦你|请|我想要?|please\s+)?\s*(?:打开一下|打开|进入|启动|关掉|关闭|退出|(?:open|launch|close|quit)\s+(?:the\s+)?)\s*"#,options:options) else{return nil}
        let head=text[verb].lowercased()
        var value=String(text[verb.upperBound...]).clean
        guard !value.isEmpty else{return nil}
        if ["打开","进入","启动","open","launch"].contains(where:head.contains) {
            value=value.replacingOccurrences(of:#"^(?:桌面上的|桌面上|桌面的)(?=.+)"#,with:"",options:options).clean
            return Self(kind:.open,name:value)
        }
        guard value.range(of:#"然后|再打开|不要|别关|除了|[，,。；;！\n]|\band\b"#,options:options)==nil else{return nil}
        let current=value.range(of:#"^(?:(?:当前|这个|该|正在使用)(?:的)?(?:应用程序|应用|软件|app)|(?:current|active|this)\s+app(?:lication)?)$"#,options:options) != nil
        if current && !head.contains("退出") && !head.contains("quit") {return Self(kind:.window,name:"")}
        if head.contains("退出") || head.contains("quit") {return Self(kind:.quit,name:value)}
        for (suffix,kind) in [(#"(?:标签页?|选项卡|页签|\btabs?)$"#,Kind.tab),(#"(?:窗口|视窗|\bwindow)$"#,Kind.window)] {
            guard let end=value.range(of:suffix,options:options) else{continue}
            value=String(value[..<end.lowerBound]).clean
            value=value.replacingOccurrences(of:#"(?:当前|这个|本|该|正在使用|的|\bcurrent|\bactive|\bthis|\s)+$"#,with:"",options:options)
            value=value.replacingOccurrences(of:#"^(?:当前|这个|该|current\s+|active\s+|this\s+)"#,with:"",options:options).clean
            if kind == .tab {
                value=value.replacingOccurrences(of:#"^浏览器(?:里|中)?的(?=.+)"#,with:"",options:options).clean
            }
            return Self(kind:kind,name:value)
        }
        return Self(kind:.close,name:value)
    }
    // On tabbed apps Cmd-W can target a document. Scope a window shortcut
    // to bundles with a known Close Window mapping. Never send Cmd-Option-W.
    func windowShortcut(bundle:String?,browser:Bool,buttonVisible:Bool)->CGEventFlags? {
        guard kind == .window || kind == .close else{return nil}
        switch bundle?.lowercased() {
        case "com.google.chrome","com.google.chrome.canary","com.apple.safari","com.apple.safaritechnologypreview",
             "com.microsoft.edgemac","org.mozilla.firefox","com.brave.browser","com.microsoft.vscode":
            return [.maskCommand,.maskShift]
        default:
            guard !browser,!buttonVisible else{return nil}
            return .maskCommand
        }
    }
    var genericBrowser:Bool {["浏览器","browser"].contains(name.folded)}
}

struct EntryHit {
    let app:NSRunningApplication
    let surface:DiveSurface
    let label:String
    let box:CGRect
}

@MainActor enum DesktopEntry {
    enum Match {
        case application(AppTarget)
        case window(EntryHit)
    }
    static func label(_ raw:String)->String {
        raw.clean.trimmingCharacters(in:CharacterSet(charactersIn:"「」“”\"‘’"))
            .replacingOccurrences(of:#"\.app$"#,with:"",options:[.regularExpression,.caseInsensitive]).folded
    }
    static func score(_ raw:String,query:String)->Int {
        let name=label(raw),key=label(query)
        guard !key.isEmpty else{return 0}
        if name==key {return 2}
        // Keep token boundaries for e.g. "Inbox - Gmail" vs "Mail".
        if key.count>=3,raw.lowercased().split(whereSeparator:{!$0.isLetter && !$0.isNumber}).contains(where:{String($0)==key}) {return 1}
        return 0
    }
    static func global(_ box:CGRect,display:CGRect)->CGRect {
        box.applying(CGAffineTransform(a:display.width,b:0,c:0,d:display.height,tx:display.minX,ty:display.minY))
    }
    // Small tab titles are easy to lose when Vision reads the full display.
    // Work on visible strips and map the results back into display coordinates.
    private static func read(_ image:CGImage,in display:CGRect,rows:[[String:Any]],tabs:Set<pid_t>?)async throws->[Word] {
        guard let tabs else{return try await recognize(image)}
        var words=[Word]()
        let bounds=CGRect(x:0,y:0,width:image.width,height:image.height)
        for window in rows.compactMap(DiveSurface.init) where window.layer==0 && tabs.contains(window.pid) {
            try Task.checkCancellation()
            let strip=CGRect(x:window.rect.minX,y:window.rect.minY,width:window.rect.width,height:min(55,window.rect.height)).intersection(display)
            guard !strip.isEmpty else{continue}
            let crop=strip.offsetBy(dx:-display.minX,dy:-display.minY).applying(CGAffineTransform(scaleX:bounds.width/display.width,y:bounds.height/display.height)).integral
            guard let part=image.cropping(to:crop) else{continue}
            for word in try await recognize(part) {
                let pixels=global(word.box,display:crop)
                let unit=pixels.applying(CGAffineTransform(scaleX:1/bounds.width,y:1/bounds.height))
                if !words.contains(where:{$0.box.intersects(unit) && $0.text==word.text}) {
                    words.append(Word(text:word.text,box:unit))
                }
            }
        }
        return words
    }
    // The full display stays local. Only the selected application window can
    // subsequently enter the normal image planner. Never persist an image.
    static func find(_ intent:EntryIntent,restrictTo:Set<pid_t>?=nil)async throws->Match? {
        let share=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        let own=share.windows.filter{$0.owningApplication?.processID==getpid()}
        var hits=[(Int,Match)]()
        for screen in share.displays {
            try Task.checkCancellation()
            let rect=CGDisplayBounds(screen.displayID)
            guard rect.width>0,rect.height>0 else{continue}
            let filter=SCContentFilter(display:screen,excludingWindows:own)
            let config=SCStreamConfiguration()
            let scale=min(2,3200/max(rect.width,rect.height))
            config.width=Int(rect.width*scale);config.height=Int(rect.height*scale);config.showsCursor=false
            let image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
            let rows=windowList()
            let words=try await read(image,in:rect,rows:rows,tabs:intent.kind == .tab ? restrictTo:nil)
            try Task.checkCancellation()
            for word in words {
                let rank=score(word.text,query:intent.name)
                guard rank>0,let primary=NSScreen.screens.first else{continue}
                let box=global(word.box,display:rect)
                let location=NSPoint(x:box.midX,y:primary.frame.maxY-box.midY)
                var id=NSWindow.windowNumber(at:location,belowWindowWithWindowNumber:0)
                if own.contains(where:{Int($0.windowID)==id}) {
                    id=NSWindow.windowNumber(at:location,belowWindowWithWindowNumber:id)
                }
                guard let row=rows.first(where:{($0[kCGWindowNumber as String] as? Int)==id}),
                      let pid=row[kCGWindowOwnerPID as String] as? pid_t,pid != getpid(),
                      let app=NSRunningApplication(processIdentifier:pid) else{continue}
                if intent.kind == .open,app.bundleIdentifier=="com.apple.finder",
                   (row[kCGWindowLayer as String] as? Int ?? 0)<0 {
                    if let item=desktopApplication(word.text) {hits.append((rank,.application(item)))}
                    continue
                }
                guard restrictTo?.contains(pid) != false,let surface=DiveSurface(row),surface.layer==0,app.activationPolicy == .regular,
                      surface.rect.contains(CGPoint(x:box.midX,y:box.midY)) else{continue}
                if (intent.kind == .tab || intent.kind == .window),box.midY-surface.rect.minY>55 {continue}
                hits.append((rank,.window(EntryHit(app:app,surface:surface,label:word.text,box:box))))
            }
        }
        guard let best=hits.map(\.0).max() else{return nil}
        let winners=hits.filter{$0.0==best}
        guard winners.count==1 else{throw Problem("Several matching desktop entries. Specify the app or a longer title.")}
        return winners[0].1
    }
    private static func desktopApplication(_ text:String)->AppTarget? {
        guard let root=FileManager.default.urls(for:.desktopDirectory,in:.userDomainMask).first,
              let files=try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:.skipsHiddenFiles) else{return nil}
        let matches=files.filter{$0.pathExtension=="app" && label($0.lastPathComponent)==label(text)}
        guard matches.count==1,let path=matches.first,let bundle=Bundle(url:path),
              let id=bundle.bundleIdentifier,bundle.executableURL != nil,!id.hasPrefix("dev.glide.macos") else{return nil}
        return AppTarget(url:path,id:id,name:path.deletingPathExtension().lastPathComponent)
    }
}

extension DesktopEntry {
    // A single tab title is often too small to change a thumbnail of the
    // entire toolbar. Compare small tiles, excluding the web page itself.
    static func tabStripChanged(_ a:CGImage,_ b:CGImage,width:CGFloat,height:CGFloat)->Bool {
        let columns=max(1,Int(ceil(width/100)))
        for column in 0..<columns {
            let tile=CGRect(x:CGFloat(column)/CGFloat(columns),y:0,width:1/CGFloat(columns),height:min(1,48/height))
            if regionChanged(a,b,tile) {return true}
        }
        return false
    }

    // A per-window stream can replace the traffic lights with a screen
    // sharing badge. Inspect the actual display before starting a stream.
    static func windowButton(_ surface:DiveSurface)async throws->CGPoint? {
        let share=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        let corner=CGRect(origin:surface.rect.origin,size:CGSize(width:min(120,surface.rect.width),height:min(62,surface.rect.height)))
        guard let screen=share.displays.first(where:{CGDisplayBounds($0.displayID).contains(corner)}) else{return nil}
        let display=CGDisplayBounds(screen.displayID)
        let own=share.windows.filter{$0.owningApplication?.processID==getpid()}
        let filter=SCContentFilter(display:screen,excludingWindows:own)
        let config=SCStreamConfiguration()
        config.sourceRect=corner.offsetBy(dx:-display.minX,dy:-display.minY)
        config.width=Int(corner.width*2);config.height=Int(corner.height*2);config.showsCursor=false
        let image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        try Task.checkCancellation()
        return closeButton(in:image,rect:corner)
    }

    // Verify all three macOS traffic lights on the focused window. Never click
    // a fixed corner on a custom title bar or when the controls are hidden.
    static func closeButton(in image:CGImage,rect:CGRect)->CGPoint? {
        let sx=CGFloat(image.width)/rect.width,sy=CGFloat(image.height)/rect.height
        guard let corner=image.cropping(to:CGRect(x:0,y:0,width:min(120,rect.width)*sx,height:min(62,rect.height)*sy)) else{return nil}
        let w=Int(min(120,rect.width)),h=Int(min(62,rect.height))
        var pixels=[UInt8](repeating:0,count:w*h*4)
        let ok=pixels.withUnsafeMutableBytes { base -> Bool in
            guard let ctx=CGContext(data:base.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
            ctx.draw(corner,in:CGRect(x:0,y:0,width:w,height:h));return true
        }
        guard ok else{return nil}
        func color(_ x:Int,_ y:Int)->Int {
            let i=(y*w+x)*4
            let r=Int(pixels[i]),g=Int(pixels[i+1]),b=Int(pixels[i+2])
            if r>190 && g<145 && b<145 && r-g>80 {return 1}
            if r>190 && g>145 && b<130 {return 2}
            if g>125 && g-r>55 && g-b>35 {return 3}
            if abs(r-g)<9 && abs(g-b)<9 && r>65 && r<235 {return 4} // disabled minimize/zoom
            return 0
        }
        guard w>=70,h>=26 else{return nil}
        for y in 8..<h-8 {
            for x in 7..<min(54,w-54) where color(x,y)==1 {
                for gap in 18...23 {
                    if (1...3).allSatisfy({n in
                        let a=x+gap*(n-1)
                        let shade=color(a,y)
                        guard shade==n || (n>1 && shade==4 && (color(a,y+6) != 4 || color(a,y-6) != 4)) else{return false}
                        return [-3,0,3].allSatisfy{color(a+$0,y)==shade && color(a,y+$0)==shade}
                    }) {return CGPoint(x:rect.minX+CGFloat(x),y:rect.minY+CGFloat(y))}
                }
            }
        }
        return nil
    }
}
