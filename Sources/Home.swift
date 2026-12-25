import SwiftUI
import AppKit

let homeSize=NSSize(width:320,height:48)

final class DiveWindow:NSWindow {
    private var anchor:NSPoint?
    private var lastLayout:NSRect?
    private var motion:CADisplayLink?
    private var startFrame=NSRect.zero
    private var target=NSRect.zero
    private var started:CFTimeInterval=0
    weak var editor:CommandTextView?

    func fitCommand(_ draft:String,activity:Bool,running:Bool,selection:Bool=false) {
        guard !styleMask.contains(.titled),let screen else{return}
        let bounds=screen.visibleFrame.insetBy(dx:10,dy:10)
        if anchor==nil || lastLayout != frame {resetAnchor()}
        guard let anchor else{return}
        let visible=editor.flatMap{$0.hasMarkedText() ? $0.string:nil} ?? draft
        let measured=ceil((visible as NSString).size(withAttributes:[.font:CommandEditor.font]).width)
        // Match the insets, settings, activity and submit controls in Home.
        let controls:CGFloat=65 + (running ? 0 : 70) + (activity ? 32 : 0) + (selection ? 32:0)
        let natural=max(homeSize.width+measured*0.48,controls+measured+46)
        let width=min(820,bounds.width,ceil(natural/2)*2)
        let editorHeight=CommandEditor.height(visible,width:width-controls-2)
        let height=homeSize.height+editorHeight-21+(running ? 16:0)
        let x=min(max(round(anchor.x-width/2),bounds.minX),bounds.maxX-width)
        let y=min(max(anchor.y-height,bounds.minY),bounds.maxY-height)
        let next=NSRect(x:x,y:y,width:width,height:height)
        if motion != nil && next == target {return}
        target=next
        startFrame=frame
        started=CACurrentMediaTime()
        if frame==next || !isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stopMotion()
            applyFrame(next)
        }else if motion==nil {
            motion=displayLink(target:self,selector:#selector(step(_:)))
            motion?.add(to:.main,forMode:.common)
        }
    }
    func resetAnchor(){
        stopMotion()
        anchor=NSPoint(x:frame.midX,y:frame.maxY)
        lastLayout=frame
    }
    func stopMotion(){
        motion?.invalidate()
        motion=nil
    }
    private func applyFrame(_ rect:NSRect){
        if frame != rect {setFrame(rect,display:false)}
        lastLayout=frame
    }
    @objc private func step(_ link:CADisplayLink){
        // A drag or automatic move takes priority over an in-flight resize.
        guard frame==lastLayout,isVisible else{resetAnchor();return}
        let t=min(1,max(0,(CACurrentMediaTime()-started)/0.145))
        let progress=1-pow(1-t,3)
        func mix(_ a:CGFloat,_ b:CGFloat)->CGFloat{round(a+(b-a)*progress)}
        let width=mix(startFrame.width,target.width)
        let height=mix(startFrame.height,target.height)
        if t>=1 {
            stopMotion()
            applyFrame(target)
            invalidateShadow()
        }else{
            applyFrame(NSRect(x:mix(startFrame.midX,target.midX)-floor(width/2),
                              y:mix(startFrame.maxY,target.maxY)-height,width:width,height:height))
        }
    }

    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {true}
    func presentation(floating:Bool) {
        stopMotion()
        anchor=nil;lastLayout=nil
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
        guard simpleHome,(window as? DiveWindow)?.editor?.hasMarkedText() != true else{return}
        guard !homeDraft.clean.isEmpty else{return}
        liveSpeech.stop()
        dispatchCommand(homeDraft)
        if running || (InkRequest.intent(homeDraft) != nil && !alert) {homeDraft=""}
    }
    func dispatchCommand(_ goal:String,launchOnly:Bool=false,voice:SpokenCommand?=nil){
        if VoiceTurn.isResume(goal) {
            if !running {continueTask(voice:voice)}
            return
        }
        if running {cancel(reason:"Updated instruction.")}
        saveCheckpoint(nil)
        if window != nil {
            switch InkRequest.intent(goal) {
            case .clear:
                if voice?.provisional != true {inkPad.reset();overlay.clear();status(Session.prompt)}
                return
            case .draw:
                if voice?.provisional != true,!inkPad.drawing {toggleInk();status(Session.prompt)}
                return
            default: break
            }
            guard prepareInkReference(provisional:voice?.provisional==true) else{return}
            clearGuidance()
        }
        let manual=selected
        text=goal
        selected=manual
        runHomeCommand(requireLaunch:launchOnly,voice:voice)
    }
    func runHomeCommand(requireLaunch:Bool=false,voice:SpokenCommand?=nil){
        guard !busy,!text.clean.isEmpty,simpleHome,appVision,axMode else{return}
        refresh()
        if requireLaunch && !launchOnly {recordIssue("Launch target changed. Please repeat.",source:"Voice");return}
        if !launchOnly && diveModel == .ark && activeArk.clean.isEmpty && localArkFile != nil {loadLocalArk()}
        guard launchOnly || closeRequest != nil || !diveKey.clean.isEmpty else{recordIssue(diveModel == .local ? CodexBridge.missing:"请在设置中激活邀请码，或在 Developer 填写 "+diveModel.service+" 密钥。",source:"Settings");return}
        guard launchOnly || ((assist || areaSelection?.ink != nil || InkRequest.intent(text) == .annotate) && capture) else{recordIssue("请在设置里开启辅助功能和屏幕录制。",source:"Settings");return}
        startDive(voice:voice)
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
        (window as? DiveWindow)?.resetAnchor()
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

private struct VoiceWave:View {
    let listening:Bool
    let meter:()->Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body:some View {
        TimelineView(.animation(minimumInterval:1/30,paused:reduceMotion || !listening)) { time in
            let moving=listening && !reduceMotion
            let t=moving ? time.date.timeIntervalSinceReferenceDate*6:0
            let level=moving ? meter():0
            HStack(spacing:2) {
                ForEach(0..<5,id:\.self) { index in
                    let peak=Double(2-abs(index-2))
                    let wave=0.5+0.5*sin(t+Double(index)*1.45)
                    let h=moving ? 4+peak*3+wave*4+level*(3+7*wave) : 6+peak*5.5
                    Capsule().fill(.white).frame(width:2.25,height:h)
                }
            }.frame(width:24,height:26)
        }.accessibilityHidden(true)
    }
}

private struct PrimaryButton:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .frame(width:34,height:34)
            .background(LinearGradient(
                colors:[Color(rgb:0xffab30),Color(rgb:0xff5817),Color(rgb:0xfc391f),Color(rgb:0xd81143)],
                startPoint:UnitPoint(x:0.21,y:0),endPoint:UnitPoint(x:0.74,y:1)),in:Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.18),lineWidth:0.6))
            .contentShape(Circle()).foregroundStyle(.white)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92:1)
            .animation(reduceMotion ? nil:.smooth(duration:0.16),value:configuration.isPressed)
    }
}

struct Home:View {
    @ObservedObject var s:Session
    @State private var settings=false
    @State private var history=false
    @ObservedObject private var live:LiveSpeech
    @AppStorage("dictationLocale") private var language="zh-CN"
    init(s:Session){
        self.s=s
        live=s.liveSpeech
    }
    @State private var hoveringVoice=false
    private var active:Bool {s.running}
    private var voicePrimary:Bool {live.enabled || (!active && s.homeDraft.clean.isEmpty)}
    private var voiceLabel:String {
        live.enabled ? "Stop Live Voice":"Start Live Voice"
    }
    private var subtitle:String {HomeEnglish.status(s.note)}
    private var ink:Color {s.dark ? .white:Color(rgb:0x142e56)}
    private var muted:Color {s.dark ? .white.opacity(0.8):Color(rgb:0x7188a9)}
    private var activity:Bool {!active && s.note != Session.prompt}
    private var placeholder:String {
        if live.enabled {return live.caption}
        if let area=s.areaSelection {return area.ink != nil ? "Ask about your marks…":"Ask about "+area.name+"…"}
        if active {return "Add a follow-up…"}
        if s.selected==0,let name=s.followUpApp?.localizedName {return "Continue in "+name+"…"}
        return "What can I do?"
    }
    var body:some View {
        HStack(spacing:0){
            Grip().frame(width:19).help("Drag to move FlashDive")
            VStack(alignment:.leading,spacing:3) {
                GeometryReader { proxy in
                    CommandEditor(draft:$s.homeDraft,color:ink,prompt:placeholder,
                        resize:{text in
                            // IME pre-edit can begin before the first character reaches homeDraft.
                            if live.enabled && !text.isEmpty {live.stop()}
                            fit(text)
                        },submit:{s.submitDraft()})
                        .frame(height:min(proxy.size.height,CommandEditor.height(s.homeDraft,width:max(1,proxy.size.width-2))))
                        .frame(maxHeight:.infinity)
                }
                .help("Press Return to run")
                .onChange(of:s.homeDraft){_,_ in
                    if !active && !s.alert {s.status(Session.prompt)}
                }
                if active {
                    HStack(spacing:6){
                        ProgressView().controlSize(.mini)
                        Text(subtitle).lineLimit(1).truncationMode(.head).help(subtitle)
                    }.font(.caption).foregroundStyle(ink.opacity(0.7))
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,5).padding(.vertical,active ? 9:0)
            if let area=s.areaSelection,!active {
                Button{s.areaSelection=nil}label:{Image(systemName:"xmark.viewfinder").foregroundStyle(.orange)}
                    .buttonStyle(CircleButton()).help("Clear selection · "+area.name)
                    .accessibilityLabel("Clear selected area")
            }
            if activity {
                Button{history=true}label:{
                    Image(systemName:"clock.arrow.circlepath").foregroundStyle(ink.opacity(0.55))
                }.buttonStyle(CircleButton()).accessibilityLabel("Activity")
            }
            if !active {
                InkBarButton(ink:s.inkPad,tint:muted){s.toggleInk()}
                Button{live.stop();settings=true}label:{Adjustments().foregroundStyle(muted)}
                    .buttonStyle(CircleButton()).help("Settings").accessibilityLabel("Settings")
                    .popover(isPresented:$settings,arrowEdge:.bottom){HomeSettings(s:s,isPresented:$settings,history:$history)}
                Spacer().frame(width:6)
            }
            if voicePrimary {
                Button{
                    if live.enabled {live.stop()}
                    else {live.start(s,language:language)}
                }label:{
                    if hoveringVoice && live.enabled {
                        RoundedRectangle(cornerRadius:3).frame(width:12,height:12)
                    }else{
                        VoiceWave(listening:live.enabled,meter:{live.meter})
                    }
                }.buttonStyle(PrimaryButton()).onHover{hoveringVoice=$0}
                    .onChange(of:live.enabled){_,_ in hoveringVoice=false}
                    .accessibilityLabel(voiceLabel).help(voiceLabel+(live.enabled ? " (Esc)":""))
            }else{
                Button{
                    if active {s.cancel(reason:"Stopped.")}else{s.submitDraft()}
                }label:{
                    if active {RoundedRectangle(cornerRadius:3).frame(width:12,height:12)}
                    else {Image(systemName:"arrow.up").font(.system(size:17,weight:.semibold))}
                }.buttonStyle(PrimaryButton())
                    .accessibilityLabel(active ? "Stop":"Run")
                    .help(active ? "Stop (Esc)":"Run (Return)")
            }
        }.padding(.trailing,7)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Grip()).background(s.dark ? Color(rgb:0x18273e):Color(rgb:0xfcfdff),in:RoundedRectangle(cornerRadius:24))
        .clipShape(RoundedRectangle(cornerRadius:24))
        .popover(isPresented:$history,arrowEdge:.bottom){HomeHistory(s:s)}
        .onChange(of:s.homeDraft,initial:true){_,_ in fit()}
        .onChange(of:live.caption){_,_ in fit()}
        .onChange(of:s.areaSelection != nil){_,_ in fit()}
        .onChange(of:activity){_,_ in fit()}
        .onChange(of:active){_,_ in fit()}
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)){_ in live.stop();s.inkPad.reset()}
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.sessionDidResignActiveNotification)){_ in live.stop();s.inkPad.reset()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)){_ in s.inkPad.reset()}
    }
    private func fit(_ draft:String?=nil){
        (s.window as? DiveWindow)?.fitCommand(live.enabled ? live.caption:(draft ?? s.homeDraft),activity:activity,running:active,selection:s.areaSelection != nil)
    }
}

@MainActor private enum HomeEnglish {
    static func status(_ text:String)->String {
        if text==Session.prompt {return "Ready"}
        if ["Answer · ","Read · ","Write · ","Transfer verified · "].contains(where:{text.hasPrefix($0)}) {return text}
        if text.hasPrefix(DiveReview.prefix) {return text}
        if text.contains("缩短指令") {return "Keep your command within 1,000 characters."}
        guard text.range(of:"[\\p{Han}]",options:.regularExpression) != nil else{return text}
        let n=text.split(whereSeparator:{!$0.isNumber}).map(String.init)
        if text.hasPrefix("第 "),let frame=n.first {
            if text.contains("等待") {return "Planning · Frame \(frame)"+(text.contains("已等") ? " · \(n.last!)s":"")}
            return "Frame \(frame) · "+(text.contains("收到") ? "Reply received":"Interrupted")
        }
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
        if text.contains("密钥") || text.contains("鉴权") {return "Activate an invite in Settings or add API keys under Developer."}
        if text.contains("CodexBridge") {return "Check CodexBridge and your Codex sign-in."}
        if text.contains("已填入") {return "Ready to edit"}
        if text.contains("辅助功能") || text.contains("权限") {return "Check Accessibility and Screen Recording."}
        if text.contains("接管") || text.contains("取消") || text.contains("Esc") {return "Stopped by user"}
        if text.contains("超时") {return "Request timed out."}
        if text.contains("应用") {return "Check the app name or select a target in Settings."}
        if text.contains("窗口") || text.contains("画面") {return "Check the target window and try again."}
        if text.contains("协议") || text.contains("模型") {return "The model could not complete this step."}
        return "Task stopped. Check Activity for details."
    }
}

private struct HomeHistory:View {
    @Environment(\.dismiss) private var dismiss
    @State private var details=false
    @ObservedObject var s:Session
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text("Activity").font(.headline)
                Spacer()
                if !s.traces.isEmpty {
                    Button {details.toggle()} label:{Image(systemName:"chart.bar.xaxis")}
                        .buttonStyle(.plain).help("Timing details").accessibilityLabel("Timing details")
                }
                if (!s.rows.isEmpty || !s.traces.isEmpty) && !s.busy {Button("Clear"){s.rows=[];s.traces=[];details=false;s.pendingRequest=nil;s.status(Session.prompt)}.buttonStyle(.plain)}
            }
            Text(HomeEnglish.status(s.note)).foregroundStyle(s.alert ? Color.orange:Color.secondary)
                .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            if let saved=s.checkpoint,saved.valid,!s.running,s.homeDraft.isEmpty {
                Button("Resume · "+(saved.app.localizedName ?? "task")){
                    dismiss()
                    DispatchQueue.main.async {s.continueTask()}
                }.disabled(s.liveSpeech.enabled)
            }
            if details && !s.traces.isEmpty {
                VStack(alignment:.leading,spacing:7) {
                    HStack {
                        Text("Timings · ms").bold()
                        Spacer()
                        Button("Copy report"){
                            let board=NSPasteboard.general
                            board.clearContents()
                            board.setString(s.traceReport,forType:.string)
                        }
                    }
                    Text("Wait / capture / OCR / model / input").foregroundStyle(.secondary)
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:8) {
                            ForEach(s.traces.indices.reversed(),id:\.self){i in
                                let t=s.traces[i]
                                VStack(alignment:.leading,spacing:3){
                                    Text("#\(t.frame)  \(t.phase) · \(t.action)  \(t.effect)").lineLimit(1)
                                    if t.intent != "—" || t.outcome != "—" {
                                        Text([t.intent,t.outcome].filter{$0 != "—"}.joined(separator:" · ")).foregroundStyle(.secondary)
                                    }
                                    Text([t.settle,t.capture,t.ocr,t.model,t.dispatch].map{String(Int($0*1000))}.joined(separator:"  /  "))
                                        .monospacedDigit().foregroundStyle(.secondary)
                                }.frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }
                    }.frame(height:210)
                    Text("No screenshots, prompts or typed text in this report.").foregroundStyle(.secondary)
                }.font(.caption)
            } else if let goal=s.pendingRequest,!s.running,s.homeDraft.isEmpty {
                Button("Edit original request"){
                    s.homeDraft=goal
                    s.pendingRequest=nil
                    s.status(Session.prompt)
                    dismiss()
                    DispatchQueue.main.async {
                        if let w=s.window as? DiveWindow {w.makeFirstResponder(w.editor)}
                    }
                }
            }
            if !details && !s.rows.isEmpty {
                ScrollView {
                    LazyVStack(spacing:0){
                        ForEach(s.rows){r in
                            HStack(spacing:8){
                                Image(systemName:r.bad ? "exclamationmark.circle":"checkmark.circle").foregroundColor(r.bad ? .orange:.green)
                                Text(r.bad ? r.title:HomeEnglish.status(r.title))
                                    .lineLimit(r.bad || r.detail=="Timing" || r.title.hasPrefix("Answer · ") ? nil:2).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                                Spacer()
                                Text(r.detail.replacingOccurrences(of:"本轮 ",with:"").replacingOccurrences(of:"本地 GPT",with:"Local GPT").replacingOccurrences(of:"本机启动",with:"Local").replacingOccurrences(of:"停止",with:"Stop")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }.frame(minHeight:34).padding(.vertical,r.bad ? 4:0)
                            Divider()
                        }
                    }
                }.frame(height:min(280,CGFloat(s.rows.count)*36+(s.rows.contains(where:{$0.bad}) ? 52:0)))
            }
        }.frame(width:352).padding(18)
    }
}
private struct HomeAccess:View {
    @ObservedObject var s:Session
    @ObservedObject var live:LiveSpeech
    @State private var developer=false
    @State private var second=""
    @State private var invite=""
    @State private var ark=""
    @State private var jev=""
    private var locked:Bool {s.busy || live.enabled}
    private func activate(){
        if s.activateInvite(invite) {invite=""}
    }
    private func back(){
        developer=false;second="";ark="";jev="";s.keychainError=nil
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack {
                if developer {
                    Label("Developer",systemImage:"chevron.left.forwardslash.chevron.right").fontWeight(.medium)
                    Spacer()
                    Button("Back"){back()}
                }else{
                    if s.invitedKeys != nil {
                        Label("Invite active",systemImage:"checkmark.seal.fill").foregroundStyle(ocean)
                    }else if s.storedKeys != nil && s.storedKeys?.invite==nil {
                        Label("Personal API keys",systemImage:"key.fill")
                    }else{
                        Text("Access").fontWeight(.medium)
                    }
                    Spacer()
                    Button("Developer"){
                        invite="";ark=s.key;jev=s.jevKey;second=s.secondaryArk;s.keychainError=nil;developer=true
                    }.disabled(locked)
                }
            }
            if developer {
                if s.storedKeys != nil {
                    Text("Parallel planning · Second Ark key").font(.caption)
                    SecureField("Second Ark API key",text:$second).textFieldStyle(.roundedBorder)
                    Text("Keeps your current access. Clear this field and save to remove the second key.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Button("Save second key"){if s.saveSecondary(second){back()}}.disabled(locked || second==s.secondaryArk)
                    Divider()
                }
                Text("DeepSeek · Volcengine Ark Coding").font(.caption)
                SecureField("Ark API key",text:$ark).textFieldStyle(.roundedBorder)
                Text("Jev · TypeSafe").font(.caption)
                SecureField("Jev API key (optional)",text:$jev).textFieldStyle(.roundedBorder)
                Text("Saving replaces existing access. Leave Jev blank to use DeepSeek for voice decisions.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Button("Save in Keychain"){if s.useDeveloperKeys(ark:ark,jev:jev){back()}}
                    .disabled(locked || ark.clean.isEmpty).buttonStyle(.borderedProminent).tint(ocean)
            }else{
                if s.invitedKeys==nil {
                    if InvitePack.resource != nil {
                        HStack{
                            SecureField("Invite code",text:$invite).textFieldStyle(.roundedBorder)
                                .onSubmit{activate()}
                            Button("Activate"){activate()}.buttonStyle(.borderedProminent).tint(ocean)
                                .disabled(locked || invite.clean.isEmpty)
                        }
                        if s.storedKeys != nil {
                            Text("Activation replaces saved access.").foregroundStyle(.secondary).font(.caption)
                        }else{
                            Link("Request an invite ↗",destination:URL(string:"mailto:zhiyugege@gmail.com?subject=FlashDive%20invite")!).font(.caption)
                        }
                    }else if s.storedKeys==nil {
                        Text("Add your API keys in Developer. Invite codes work in the release DMG.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if s.storedKeys != nil {
                    HStack{
                        Label("Saved in Keychain",systemImage:"lock").foregroundStyle(.secondary)
                        Spacer()
                        Button("Forget"){s.forgetProviderKeys();invite=""}.disabled(locked)
                    }.font(.caption)
                }
            }
            if locked {Text("Stop the task and Live Voice to change access.").font(.caption).foregroundStyle(.secondary)}
            if let error=s.keychainError {Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)}
        }.controlSize(.small)
    }
}

private struct DoubaoSettings:View {
    @ObservedObject var s:Session
    @ObservedObject var live:LiveSpeech
    @AppStorage(DoubaoASR.preferenceKey) private var enabled=false
    @State private var speechKey=""
    @State private var error:String?
    private var saved:Bool {s.storedKeys?.doubao != nil}
    private func save(_ key:String) {
        if s.saveDoubao(key) {
            speechKey="";error=nil;enabled = !key.isEmpty
        }else{error=s.keychainError ?? "Save access first."}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            if saved {
                Toggle("Prefer Doubao ASR",isOn:$enabled)
            }else{
                Text("Doubao ASR · optional").fontWeight(.medium)
            }
            Text("When enabled, Live Voice streams microphone audio and your vocabulary to Volcengine. Charges may apply. Falls back to local recognition.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if s.storedKeys != nil {
                SecureField("Volcengine Speech API key",text:$speechKey)
                    .accessibilityLabel("Volcengine Speech API key")
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Save & use Doubao"){save(speechKey)}.disabled(speechKey.clean.isEmpty)
                    if saved {Button("Remove key"){save("")}}
                }
                if let error {Text(error).font(.caption).foregroundStyle(.orange)}
            }else{
                Text("Activate an invite or save developer access first.").font(.caption).foregroundStyle(.secondary)
            }
        }.controlSize(.small).disabled(s.busy || live.enabled)
    }
}

private struct HomeSettings:View {
    @State private var contentHeight:CGFloat=460
    @AppStorage(ExperimentalASR.preferenceKey) private var senseVoice=false
    @AppStorage(VoiceRecognition.termsKey) private var vocabulary=""
    @ObservedObject var s:Session
    @AppStorage("dictationLocale") private var language="zh-CN"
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
                Text("FlashDive").font(.headline)
                Spacer()
                Button{isPresented=false;DispatchQueue.main.async{history=true}}label:{Image(systemName:"clock.arrow.circlepath")}.help("Activity")
                Button{s.dark.toggle()}label:{Image(systemName:s.dark ? "sun.max":"moon")}.help("Change appearance")
                Button{isPresented=false}label:{Image(systemName:"xmark")}.help("Close")
            }.buttonStyle(CircleButton())
            ScrollView {
                VStack(alignment:.leading,spacing:10){
                    HomeAccess(s:s,live:s.liveSpeech)
                    Text("Visual tasks send the selected window, commands and recent context to DeepSeek via Ark. Explicit transfers may include matching text from another app.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Divider()
                    Toggle("Parallel planning",isOn:$s.dualPlanning)
                        .disabled(s.busy || s.liveSpeech.enabled || s.secondaryArk.isEmpty)
                        .onChange(of:s.dualPlanning){ _, enabled in
                            UserDefaults.standard.set(enabled,forKey:"dualPlanning")
                        }
                    Text(s.secondaryArk.isEmpty ? "Add a second Ark key under Developer after saving access." : "Sends the request, app, recent action names and filtered control labels to a second Ark key. May use two requests per step.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Toggle("Structure context",isOn:$s.structureContext)
                        .disabled(!s.dualPlanning || s.busy || s.liveSpeech.enabled)
                        .onChange(of:s.structureContext){ _, enabled in
                            UserDefaults.standard.set(enabled,forKey:"structureContext")
                        }
                    Text("Adds visible headings and groups to the second Ark request. Uses Chrome on approved sites with the optional extension, otherwise Accessibility.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    if s.structureContext {
                        let folder=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlashDive/Chrome")
                        if FileManager.default.fileExists(atPath:folder.appendingPathComponent("manifest.json").path) {
                            Button("Show Chrome extension folder"){NSWorkspace.shared.activateFileViewerSelecting([folder])}
                        }
                    }
                    Divider()
                    Toggle("Jev visual recovery",isOn:$s.jevGrounding)
                        .disabled(s.busy || (s.activeJev.isEmpty && !s.jevGrounding))
                        .onChange(of:s.jevGrounding){ _, enabled in
                            UserDefaults.standard.set(enabled,forKey:"jevGrounding")
                        }
                    Text("After a navigation click shows no change and no usable alternative remains, TypeSafe can receive the window image, request, app, click position and recent action hints.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Divider()
                    Text("Live Voice").font(.subheadline.weight(.semibold))
                    Text("Click the waveform to listen and run commands automatically. Typing or pressing Esc stops Live Voice.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    DoubaoSettings(s:s,live:s.liveSpeech)
                    Picker("Start decision",selection:$s.voiceGate){
                        ForEach(VoiceGate.allCases,id:\.self){Text($0.rawValue).tag($0)}
                    }
                    Text("Partial transcripts and the last voice command go to "+s.voiceGate.rawValue+".")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Picker("Local language",selection:$language){
                        Text("中文（普通话）").tag("zh-CN")
                        Text("English (US)").tag("en-US")
                    }
                    Toggle("SenseVoice + Silero · Beta",isOn:$senseVoice)
                        .disabled(s.liveSpeech.enabled || s.busy || (!ExperimentalASR.available && !senseVoice))
                    if senseVoice || !ExperimentalASR.available {
                        Text(ExperimentalASR.available ? "Local fallback uses SenseVoice, then Apple Speech. Vocabulary applies to Apple and Doubao." : "Local recognition uses Apple Speech.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    TextField("Voice vocabulary · names, apps, terms",text:$vocabulary)
                        .textFieldStyle(.roundedBorder)
                        .help("Up to 24 comma-separated terms. Shared with Doubao when enabled. Applies at next mic start.")
                    VoiceShortcutSettings()
                    Button {
                        isPresented=false
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.18){s.selectArea()}
                    } label:{Label("Select area…    ⇧⌘R",systemImage:"viewfinder")}
                        .help("Drag inside one window. The model receives that window with a blue outline.")
                    Picker("Target",selection:$s.selected){
                        Text("Automatic").tag(pid_t(0))
                        ForEach(s.apps,id:\.processIdentifier){app in Text(app.localizedName ?? "App").tag(app.processIdentifier)}
                    }
                    .onChange(of:s.selected){_,pid in if pid != 0 {s.areaSelection=nil}}
                    if s.hasTaskMemory || s.checkpoint != nil {
                        HStack {
                            Text("Session · "+String(s.taskMemoryCount)+" / 8").lineLimit(1).foregroundStyle(.secondary)
                            Spacer()
                            Button("New session"){s.areaSelection=nil;s.resetConversation();isPresented=false}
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
                }.frame(maxWidth:.infinity,alignment:.leading)
                 .fixedSize(horizontal:false,vertical:true)
                 .onGeometryChange(for:CGFloat.self,of:{ceil($0.size.height)}){height in
                    if height>0 {contentHeight=height}
                 }
            }.scrollBounceBehavior(.basedOnSize)
             .frame(height:min(contentHeight,max(100,min(540,(s.window?.screen?.visibleFrame.height ?? 810)-240))))
            Divider()
            HStack{
                Text("v"+(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")).foregroundStyle(.secondary).font(.caption)
                if ProviderKeys.local {
                    Label("Local signature",systemImage:"checkmark.seal").font(.caption)
                        .help("Use install-local.sh for updates to keep this app identity.")
                }
                Spacer()
                Button("Quit FlashDive"){NSApp.terminate(nil)}
            }.buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
        }.padding(18).frame(width:354).onAppear{s.refresh()}
        .onChange(of:s.voiceGate){_,value in
            if ProviderKeys.supported {UserDefaults.standard.set(value.rawValue,forKey:"voiceGate")}
        }
    }
}
