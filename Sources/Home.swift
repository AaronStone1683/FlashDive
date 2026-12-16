import SwiftUI
import AppKit

let homeSize=NSSize(width:320,height:60)
final class DiveWindow:NSWindow {
    private var anchor:NSPoint?
    private var lastLayout:NSRect?

    func fitCommand(_ draft:String,activity:Bool,running:Bool) {
        guard styleMask == .borderless, let screen else{return}
        let bounds=screen.visibleFrame.insetBy(dx:10,dy:10)
        if lastLayout != frame {anchor=NSPoint(x:frame.midX,y:frame.maxY)}
        guard let anchor else{return}
        let font=CommandEditor.font
        let text=NSAttributedString(string:draft+"\u{200b}",attributes:[.font:font])
        let measured=ceil(text.size().width)
        // Reserve the drag margin, controls and caret. Short commands keep some breathing room.
        let controls:CGFloat=24+5+42+9+12+(running ? 0:42)+(activity ? 32:0)
        let natural=max(homeSize.width+measured*0.46,controls+measured)
        let width=min(820,bounds.width,ceil(natural/2)*2)
        let editorHeight=CommandEditor.height(draft,width:width-controls+12)
        let height=homeSize.height+editorHeight-21+(running ? 14:0)
        let x=min(max(round(anchor.x-width/2),bounds.minX),bounds.maxX-width)
        let y=min(max(anchor.y-height,bounds.minY),bounds.maxY-height)
        let next=NSRect(x:x,y:y,width:width,height:height)
        guard next != frame else{return}
        setFrame(next,display:true)
        lastLayout=frame
        invalidateShadow()
    }

    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {true}
    func presentation(floating:Bool) {
        styleMask=floating ? .borderless:[.titled,.closable,.miniaturizable,.fullSizeContentView]
        if !floating {titlebarAppearsTransparent=true;titleVisibility = .hidden;titlebarSeparatorStyle = .none}
        isOpaque=false;backgroundColor = .clear
        hasShadow=true
        level=floating ? .floating:.normal
        collectionBehavior=floating ? [.canJoinAllSpaces,.fullScreenAuxiliary]:[.managed]
        invalidateShadow()
    }
}

extension Session {
    func submitDraft() {
        guard simpleHome,!homeDraft.clean.isEmpty else{return}
        if running {cancel(reason:"Updated instruction.")}
        let manual=selected
        text=homeDraft
        selected=manual
        runHomeCommand()
        if running {homeDraft=""}
    }
    func runHomeCommand(){
        guard !busy,!text.clean.isEmpty,simpleHome,appVision,axMode else{return}
        refresh()
        if !launchOnly && diveModel == .ark && key.clean.isEmpty && localArkFile != nil {loadLocalArk()}
        guard launchOnly || !diveKey.clean.isEmpty else{status(diveModel == .local ? CodexBridge.missing:"请在设置里填写 "+diveModel.service+" 密钥。",true);return}
        guard launchOnly || (assist && capture) else{status("请在设置里开启辅助功能和屏幕录制。",true);return}
        startDive()
    }

    func showHome(_ enabled:Bool) {
        guard !busy,!trial.running else{return}
        page=1;history=false
        if enabled {axMode=true;appVision=true}
        if enabled {homeDraft=text} else {text=homeDraft}
        simpleHome=enabled
        guard let window else{return}
        (window as? DiveWindow)?.presentation(floating:enabled)
        let size=enabled ? homeSize:fullSize
        let screen=window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        let x=min(max(window.frame.midX-size.width/2,screen.minX),screen.maxX-size.width)
        let y=min(max(window.frame.midY-size.height/2,screen.minY),screen.maxY-size.height)
        window.setFrame(NSRect(origin:CGPoint(x:x,y:y),size:size),display:true)
        refresh()
    }

    // Move the bar out of the path of a synthetic pointer, then let WindowServer
    // verify the real destination as usual. Never click through an unknown panel.
    func avoidBar(_ p:CGPoint) {
        guard simpleHome,let window,let primary=NSScreen.screens.first,let screen=window.screen else{return}
        let point=NSPoint(x:p.x,y:primary.frame.maxY-p.y)
        let frame=window.frame
        guard frame.insetBy(dx:-10,dy:-10).contains(point) else{return}
        let visible=screen.visibleFrame
        let y=point.y>visible.midY ? visible.minY+22:visible.maxY-frame.height-22
        window.setFrameOrigin(NSPoint(x:frame.minX,y:y))
    }
}

private extension DiveModel {
    var title:String {self == .local ? "Local GPT":rawValue}
    var destination:String {
        switch self {
        case .local:return "Codex cloud via CodexBridge"
        case .ark:return "DeepSeek via Ark"
        case .astra:return "Astra via Portdan"
        }
    }
}

private struct Adjustments:View {
    var body:some View {
        Canvas{ctx,size in
            for (y,x) in [(5.5,12.5),(14.5,7.5)] {
                var path=Path()
                path.move(to:CGPoint(x:2,y:y));path.addLine(to:CGPoint(x:x-2.1,y:y))
                path.move(to:CGPoint(x:x+2.1,y:y));path.addLine(to:CGPoint(x:18,y:y))
                path.addEllipse(in:CGRect(x:x-2.1,y:y-2.1,width:4.2,height:4.2))
                ctx.stroke(path,with:.foreground,style:StrokeStyle(lineWidth:1.55,lineCap:.round))
            }
        }.frame(width:20,height:20)
    }
}

struct Home:View {
    @ObservedObject var s:Session
    @State private var settings=false
    @State private var history=false
    @FocusState private var editing:Bool
    private var active:Bool {s.running}
    private var subtitle:String {HomeEnglish.status(s.note)}
    private var ink:Color {s.dark ? .white:Color(rgb:0x142e56)}
    private var activity:Bool {!active && s.note != Session.prompt}
    private var placeholder:String {
        if active {return "Add a follow-up…"}
        if s.selected==0,let name=s.followUpApp?.localizedName {return "Continue in "+name+"…"}
        return "What can I do?"
    }
    var body:some View {
        HStack(spacing:0){
            Grip().frame(width:24).help("Drag to move Glide")
            VStack(alignment:.leading,spacing:4) {
                GeometryReader { proxy in
                    CommandEditor(draft:$s.homeDraft,color:ink,submit:run)
                        .overlay(alignment:.leading) {
                            if s.homeDraft.isEmpty {
                                Text(placeholder).lineLimit(1).font(.system(size:16))
                                    .foregroundStyle(ink.opacity(0.55)).allowsHitTesting(false)
                            }
                        }
                        .frame(height:CommandEditor.height(s.homeDraft,width:proxy.size.width))
                        .frame(maxHeight:.infinity)
                }
                    .help("Press Return to run")
                    .onChange(of:s.homeDraft){_,_ in if !active {s.status(Session.prompt)}}
                if active {
                    HStack(spacing:6){
                        ProgressView().controlSize(.mini)
                        Text(subtitle).lineLimit(1).truncationMode(.head).help(subtitle)
                    }.font(.caption).foregroundStyle(ink.opacity(0.7))
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,5).padding(.vertical,active ? 15:0)
            if activity {
                Button{history=true}label:{
                    Image(systemName:s.alert ? "exclamationmark.circle.fill":"clock.arrow.circlepath")
                        .foregroundStyle(s.alert ? Color.orange:ink.opacity(0.55))
                }.buttonStyle(CircleButton()).accessibilityLabel("Activity")
            }
            if !active {
                Button{settings=true}label:{Adjustments().foregroundStyle(s.dark ? Color.white.opacity(0.8):Color(rgb:0x7188a9))}
                    .buttonStyle(CircleButton()).help("Settings").accessibilityLabel("Settings")
                    .popover(isPresented:$settings,arrowEdge:.bottom){HomeSettings(s:s,isPresented:$settings,history:$history)}
                    .padding(.trailing,10)
            }
            Button{
                if active {s.cancel(reason:"Stopped.")}
                else if s.homeDraft.clean.isEmpty {editing=true}
                else {run()}
            }label:{
                ZStack {
                    Circle().fill(LinearGradient(colors:[Color(rgb:0x52d8ff),Color(rgb:0x2580fe),Color(rgb:0x3445f8)],startPoint:.topLeading,endPoint:.bottomTrailing))
                    if active {RoundedRectangle(cornerRadius:3).fill(.white).frame(width:14,height:14)}
                    else {Image(systemName:"arrow.up").font(.system(size:21,weight:.semibold)).foregroundStyle(.white)}
                }.frame(width:42,height:42).contentShape(Circle())
            }.buttonStyle(.plain)
                .opacity(!active && s.homeDraft.clean.isEmpty ? 0.85:1)
                .accessibilityLabel(active ? "Stop":"Run")
                .help(active ? "Stop (Esc)":s.homeDraft.clean.isEmpty ? "Type a command":"Run (Return)")
        }.padding(.trailing,9)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Grip()).background(s.dark ? Color(rgb:0x18273e):Color(rgb:0xfcfdff),in:RoundedRectangle(cornerRadius:30))
        .clipShape(RoundedRectangle(cornerRadius:30))
        .popover(isPresented:$history,arrowEdge:.bottom){HomeHistory(s:s)}
        .onAppear {editing=true}
        .onChange(of:s.homeDraft,initial:true){_,_ in fit()}
        .onChange(of:activity){_,_ in fit()}
        .onChange(of:active){_,_ in fit()}
        .onChange(of:s.alert){_,alert in if alert && !active {history=true}}
    }
    private func fit(){
        (s.window as? DiveWindow)?.fitCommand(s.homeDraft,activity:activity,running:active)
    }
    private func run(){
        s.submitDraft()
    }
}

@MainActor private enum HomeEnglish {
    static func status(_ text:String)->String {
        if text==Session.prompt {return "Ready"}
        if text.contains("缩短指令") {return "Keep your command within 1,000 characters."}
        guard text.range(of:"[\\p{Han}]",options:.regularExpression) != nil else{return text}
        let n=text.split(whereSeparator:{!$0.isNumber}).map(String.init)
        if text.hasPrefix("第 "),let frame=n.first {
            if text.contains("等待") {return "Planning · Frame \(frame)"+(text.contains("已等") ? " · \(n.last!)s":"")}
            return "Frame \(frame) · "+(text.contains("收到") ? "Reply received":"Interrupted")
        }
        if text.hasPrefix("模型交还控制。") {return "Model stopped · "+String(text.dropFirst("模型交还控制。".count))}
        if text.hasPrefix("重新规划未解决问题") {return "Replanning stopped · "+String(text.dropFirst("重新规划未解决问题。".count))}
        if text.contains("阻止连续重复") {return "Stopped a repeated action that made no progress."}
        if text.contains("无法确认新文件") {return "Could not verify the new document, filename or destination."}
        if text.contains("文件夹访问权限") {return "Allow access to the destination folder in System Settings."}
        if text.contains("文件内容与指令不符") {return "Saved content did not match. No overwrite attempted."}
        if text.contains("单行文件内容") {return "Use one line of up to 240 characters."}
        if text.contains("文件已存在") {return "File already exists or is not empty. No overwrite."}
        if text.contains("失去焦点") {return "The target app lost focus."}
        if text.contains("无关窗口") {return "An unrelated window became active."}
        if text.contains("安全输入") {return "Secure keyboard input is active."}
        if text.hasPrefix("执行 ") {return text.replacingOccurrences(of:"执行 ",with:"Step ")}
        if text.hasPrefix("模型结束") {return "Finished · \(n.first ?? "0") steps"}
        if text.hasPrefix("已保存") {return "Saved and verified"}
        if text.hasPrefix("已打开") {return "Opened "+text.dropFirst(3)}
        if text.hasPrefix("正在打开") {return "Opening app…"}
        if text.hasPrefix("已连接") {return "Connected"}
        if text.contains("识别应用") {return "Finding the app…"}
        if text.contains("重新截图") {return "Refreshing the window…"}
        if text.contains("密钥") || text.contains("鉴权") {return "Check your model credentials in Settings."}
        if text.contains("CodexBridge") {return "Check CodexBridge and your Codex sign-in."}
        if text.contains("已填入") {return "Ready to edit"}
        if text.contains("辅助功能") || text.contains("权限") {return "Check Accessibility and Screen Recording."}
        if text.contains("接管") || text.contains("取消") || text.contains("Esc") {return "Stopped by user"}
        if text.contains("超时") {return "Request timed out."}
        if text.contains("应用") {return "Check the app name or select a target in Settings."}
        if text.contains("窗口") || text.contains("画面") {return "Check the target window and try again."}
        if text.contains("协议") || text.contains("模型") {return "The model could not complete this step."}
        return "Task stopped. See Advanced tools for details."
    }
}

private struct HomeHistory:View {
    @ObservedObject var s:Session
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text("Activity").font(.headline)
                Spacer()
                if !s.rows.isEmpty && !s.busy {Button("Clear"){s.rows=[];s.status(Session.prompt)}.buttonStyle(.plain)}
            }
            Text(HomeEnglish.status(s.note)).foregroundStyle(s.alert ? Color.orange:Color.secondary)
            if !s.rows.isEmpty {
                ScrollView {
                    LazyVStack(spacing:0){
                        ForEach(s.rows){r in
                            HStack(spacing:8){
                                Image(systemName:r.bad ? "exclamationmark.circle":"checkmark.circle").foregroundColor(r.bad ? .orange:.green)
                                Text(HomeEnglish.status(r.title)).lineLimit(2)
                                Spacer()
                                Text(r.detail.replacingOccurrences(of:"本轮 ",with:"").replacingOccurrences(of:"本地 GPT",with:"Local GPT").replacingOccurrences(of:"本机启动",with:"Local").replacingOccurrences(of:"停止",with:"Stop")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }.frame(minHeight:34)
                            Divider()
                        }
                    }
                }.frame(height:min(280,CGFloat(s.rows.count)*36))
            }
        }.frame(width:352).padding(18)
    }
}
private struct HomeSettings:View {
    @ObservedObject var s:Session
    @Binding var isPresented:Bool
    @Binding var history:Bool
    func access(_ name:String,_ label:String,_ enabled:Bool)->some View{
        Button {
            isPresented=false
            s.settings(name)
        }label:{
            Label(label,systemImage:enabled ? "checkmark.circle.fill":"arrow.up.right.circle").font(.system(size:12))
                .foregroundStyle(enabled ? Color.secondary:ocean)
        }.buttonStyle(.plain).disabled(enabled)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text("Glide").font(.headline)
                Spacer()
                Button{isPresented=false;DispatchQueue.main.async{history=true}}label:{Image(systemName:"clock.arrow.circlepath")}.help("Activity")
                Button{s.dark.toggle()}label:{Image(systemName:s.dark ? "sun.max":"moon")}.help("Change appearance")
                Button{isPresented=false}label:{Image(systemName:"xmark")}.help("Close")
            }.buttonStyle(CircleButton())
            Picker("Model",selection:$s.diveModel){
                ForEach(DiveModel.allCases,id:\.self){m in Text(m.title).tag(m)}
            }
            if s.diveModel == .local {BridgeStatus()}
            else if s.diveModel == .astra {SecureField("Portdan API key",text:$s.astraKey)}
            else {
                HStack {
                    SecureField("Ark API key",text:$s.key)
                    if s.key.isEmpty && s.localArkFile != nil {Button("Load key"){s.loadLocalArk()}.controlSize(.small)}
                }
            }
            Text("Commands, recent requests for this app, actions and window images go to "+s.diveModel.destination+".")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Picker("Target",selection:$s.selected){
                Text("Automatic").tag(pid_t(0))
                ForEach(s.apps,id:\.processIdentifier){app in Text(app.localizedName ?? "App").tag(app.processIdentifier)}
            }
            if let app=s.followUpApp {
                HStack {
                    Text("Continuing in "+(app.localizedName ?? "app")).lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    Button("New session"){s.resetConversation();isPresented=false}
                }.font(.callout)
            }
            Picker("Pointer",selection:$s.pointer){
                Text("System").tag(DivePointer.system)
                Text("Virtual").tag(DivePointer.virtual)
                Text("HID").tag(DivePointer.hid)
            }
            Divider()
            HStack(spacing:20){
                access("Accessibility","Accessibility",s.assist)
                access("ScreenCapture","Screen Recording",s.capture)
            }
            Divider()
            HStack{
                Button("Advanced tools…"){isPresented=false;DispatchQueue.main.async{s.showHome(false)}}
                Spacer()
                Button("Quit Glide"){NSApp.terminate(nil)}
            }.buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
        }.padding(18).frame(width:354).onAppear{s.refresh()}
    }
}

private struct BridgeStatus:View {
    @State private var revision=0
    @State private var message="Checking connection…"
    @State private var checking=true
    var body:some View {
        HStack{
            Text(message).font(.caption).fixedSize(horizontal:false,vertical:true)
            Spacer()
            Button("Retry"){revision+=1}.disabled(checking).controlSize(.small)
        }.task(id:revision){
            checking=true
            defer{checking=false}
            do{try await CodexBridge.check();message="codex-local · Connected"}
            catch{if !Task.isCancelled {message=HomeEnglish.status(error.localizedDescription)}}
        }
    }
}
