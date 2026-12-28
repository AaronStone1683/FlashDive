import SwiftUI
import AVFoundation
import Speech

private let ember=Color(rgb:0xec5025)
private let sunset=LinearGradient(colors:[Color(rgb:0xffa233),Color(rgb:0xff511d),Color(rgb:0xdf2046)],startPoint:.topLeading,endPoint:.bottomTrailing)

private extension View {
    func settingsCard()->some View {
        self.frame(maxWidth:.infinity,alignment:.leading)
            .background(.background.opacity(0.78),in:RoundedRectangle(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(.primary.opacity(0.07)))
    }
    func settingNote()->some View {
        self.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
}

private struct PaneBody<Content:View>:View {
    @State private var height:CGFloat=300
    @ViewBuilder let content:()->Content
    var body:some View {
        ScrollView {
            content().frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,2)
                .onGeometryChange(for:CGFloat.self,of:{ceil($0.size.height)}){h in if h>0 {height=h}}
        }.scrollBounceBehavior(.basedOnSize)
            .frame(height:min(height,max(110,min(470,(NSScreen.main?.visibleFrame.height ?? 810)-260))))
    }
}

struct HomeSettings:View {
    enum Pane:String {case home="FlashDive",access="Access & API Keys",voice="Live Voice",controls="Controls",permissions="Permissions"}
    @ObservedObject var s:Session
    @Binding var isPresented:Bool
    @Binding var history:Bool
    @State var pane:Pane = .home
    @AppStorage(DoubaoASR.preferenceKey) private var cloud=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func open(_ page:Pane) {
        withAnimation(reduceMotion ? nil:.easeInOut(duration:0.16)){pane=page}
    }
    private var accessStatus:String {
        if s.keychainError != nil {return "Check access"}
        if s.invitedKeys != nil {return "Invite active"}
        return s.storedKeys==nil ? "Set up":"Personal keys"
    }
    private var ready:Bool {s.assist && s.capture}
    private var voiceStatus:String {
        if cloud && s.storedKeys?.doubao != nil {return "Doubao"}
        return "On device"
    }
    private func link(_ page:Pane,_ symbol:String,_ summary:String,attention:Bool=false)->some View {
        Button {open(page)} label:{
            HStack(spacing:10){
                Image(systemName:symbol).font(.system(size:14,weight:.semibold)).foregroundStyle(.white)
                    .frame(width:26,height:26).background(sunset,in:RoundedRectangle(cornerRadius:8))
                Text(page.rawValue).fontWeight(.medium).layoutPriority(1)
                Spacer(minLength:2)
                Text(summary).font(.system(size:12)).foregroundStyle(attention ? ember:Color.secondary).lineLimit(1)
                Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(.tertiary)
            }.padding(.horizontal,12).frame(height:48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(page.rawValue).accessibilityValue(summary)
    }
    private var overview:some View {
        VStack(spacing:12) {
            VStack(spacing:0) {
                link(.access,"key.fill",accessStatus,attention:s.keychainError != nil || s.storedKeys==nil)
                Divider().padding(.leading,48)
                link(.voice,"waveform",voiceStatus)
                Divider().padding(.leading,48)
                link(.controls,"slider.horizontal.3",s.selected==0 ? "Automatic":(s.target?.localizedName ?? "Selected"))
                Divider().padding(.leading,48)
                link(.permissions,"checkmark.shield.fill",ready ? "Ready":"Action needed",attention:!ready)
            }.settingsCard()
            HStack {
                Text("Session")
                Text(s.hasTaskMemory ? "\(s.taskMemoryCount) / 8":"Empty").foregroundStyle(.secondary)
                Spacer()
                Button("New session"){
                    s.areaSelection=nil;s.resetConversation();isPresented=false
                }.buttonStyle(.plain).foregroundStyle(ember).disabled(s.busy || (!s.hasTaskMemory && s.checkpoint==nil && s.areaSelection==nil && s.selected==0))
            }.padding(.horizontal,6).padding(.vertical,4)
            Divider()
            HStack {
                Text("v"+(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""))
                Spacer()
                Button("Quit FlashDive"){NSApp.terminate(nil)}.buttonStyle(.plain)
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
    private var header:some View {
        HStack(spacing:9) {
            if pane == .home {
                asset("Icon").resizable().scaledToFit().frame(width:32,height:32)
            } else {
                Button{open(.home)} label:{Image(systemName:"chevron.left")}.help("Back").accessibilityLabel("Back")
            }
            Text(pane.rawValue).font(.system(size:16,weight:.semibold))
            Spacer()
            if pane == .home {
                Button{isPresented=false;DispatchQueue.main.async{history=true}}label:{Image(systemName:"clock.arrow.circlepath")}.help("Activity").accessibilityLabel("Activity")
            }
            Button{isPresented=false}label:{Image(systemName:"xmark")}.help("Close").accessibilityLabel("Close")
        }.buttonStyle(CircleButton()).frame(height:32)
    }
    private var controls:some View {
        VStack(alignment:.leading,spacing:14) {
            VStack(alignment:.leading,spacing:12) {
                Picker("Target",selection:$s.selected){
                    Text("Automatic").tag(pid_t(0))
                    ForEach(s.apps,id:\.processIdentifier){app in Text(app.localizedName ?? "App").tag(app.processIdentifier)}
                }.onChange(of:s.selected){_,pid in if pid != 0 {s.areaSelection=nil}}
                Divider()
                Button {
                    isPresented=false
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.18){s.selectArea()}
                } label:{
                    HStack {Label("Select area…",systemImage:"viewfinder");Spacer();Text("⇧⌘R").foregroundStyle(.secondary)}
                }.buttonStyle(.plain)
                Text("Area selection marks a region in the full window image sent to the model.").settingNote()
            }.padding(13).settingsCard()
            VoiceShortcutSettings().padding(13).settingsCard()
            if s.structureContext && s.dualPlanning {
                let folder=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlashDive/Chrome")
                if FileManager.default.fileExists(atPath:folder.appendingPathComponent("manifest.json").path) {
                    Button("Show Chrome extension folder"){NSWorkspace.shared.activateFileViewerSelecting([folder])}
                }
            }
        }.disabled(s.busy)
    }
    private var voice:some View {
        VoicePreferences(s:s,live:s.liveSpeech,cloud:$cloud){open(.access)}
    }
    private func permission(_ name:String,_ title:String,_ allowed:Bool)->some View {
        Button {
            isPresented=false
            if name=="Accessibility" || name=="ScreenCapture" {s.settings(name)}
            else if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+name){NSWorkspace.shared.open(url)}
        } label:{
            HStack {
                Text(title);Spacer()
                Image(systemName:allowed ? "checkmark.circle.fill":"arrow.up.right.circle")
                    .foregroundStyle(allowed ? Color.green:ember)
            }.padding(12).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(allowed).accessibilityValue(allowed ? "Allowed":"Open System Settings")
    }
    private var permissions:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Desktop control").font(.headline)
            VStack(spacing:0) {
                permission("Accessibility","Accessibility",s.assist);Divider()
                permission("ScreenCapture","Screen Recording",s.capture)
            }.settingsCard()
            Text("Live Voice · optional").font(.headline).padding(.top,3)
            VStack(spacing:0) {
                permission("Microphone","Microphone",AVCaptureDevice.authorizationStatus(for:.audio) == .authorized);Divider()
                permission("SpeechRecognition","Speech Recognition",SFSpeechRecognizer.authorizationStatus() == .authorized)
            }.settingsCard()
            Text("Start Live Voice to request microphone access. Speech Recognition is used by Apple Speech.").settingNote()
        }
    }
    var body:some View {
        VStack(spacing:13) {
            header
            switch pane {
            case .home:overview
            case .access:AccessPreferences(s:s,live:s.liveSpeech,draft:s.accessDraft){open(.home)}
            case .voice:PaneBody{voice}
            case .controls:PaneBody{controls}
            case .permissions:PaneBody{permissions}
            }
        }.padding(17).frame(width:364).tint(ember)
            .onAppear{s.refresh()}
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in s.refresh()}
    }
}

private struct VoicePreferences:View {
    @ObservedObject var s:Session
    @ObservedObject var live:LiveSpeech
    @Binding var cloud:Bool
    let access:()->Void
    @AppStorage("dictationLocale") private var language=VoiceRecognition.defaultLanguage
    @AppStorage(VoiceRecognition.termsKey) private var terms=""
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            VStack(alignment:.leading,spacing:10){
                if s.storedKeys?.doubao != nil {
                    Picker("Transcription",selection:$cloud) {
                        Text("On device").tag(false);Text("Doubao").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    Text("Doubao sends microphone audio and vocabulary to Volcengine while listening. Charges may apply. Falls back to on-device recognition.").settingNote()
                }else{
                    Text("On-device transcription").fontWeight(.medium)
                    Button("Add a Doubao Speech key…",action:access).buttonStyle(.link)
                }
                Divider()
                Picker("Local language",selection:$language){
                    Text("中文（普通话）").tag("zh-CN")
                    Text("English (US)").tag("en-US")
                }
            }.padding(13).settingsCard()
            VStack(alignment:.leading,spacing:8) {
                Text("Vocabulary").fontWeight(.medium)
                TextField("Names, apps and terms",text:$terms).textFieldStyle(.roundedBorder)
                Text("Up to 24 comma-separated terms. Applies at the next mic start.").settingNote()
            }.padding(13).settingsCard()
            Text("Voice decisions use "+s.voiceGate.rawValue+". Partial transcripts and your previous voice command may be sent. Typing or Esc stops listening.").settingNote()
        }.disabled(s.busy || live.enabled)
    }
}

private struct AccessPreferences:View {
    @ObservedObject var s:Session
    @ObservedObject var live:LiveSpeech
    @State var draft:AccessDraft
    let done:()->Void
    @State private var editing:AccessDraft.Field?
    @State private var error:String?
    @State private var confirmForget=false
    private var locked:Bool {s.busy || live.enabled}
    private var saved:ProviderKeys? {s.storedKeys}
    private var hasInvite:Bool {InvitePack.resource != nil || saved?.invite != nil}
    private var hasJev:Bool {draft.inviteMode || !draft.value(.jev,saved).isEmpty}
    private var hasSecond:Bool {!draft.value(.second,saved).isEmpty}
    private func field(_ id:AccessDraft.Field,_ label:String,_ hint:String,required:Bool=false)->some View {
        let existing = !s.accessDraft.value(id,saved).isEmpty
        let changed = draft.edits[id] != nil
        let present = !draft.value(id,saved).isEmpty
        let show = editing==id || (required && !existing) || (changed && present)
        return VStack(alignment:.leading,spacing:7) {
            HStack(spacing:7) {
                if present && !changed {Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Saved")}
                Text(label).font(.system(size:13,weight:.medium))
                Spacer()
                if changed || editing==id {
                    Button("Cancel"){draft.edits[id]=nil;editing=nil;error=nil}
                }else if existing {
                    Menu {
                        Button("Replace…"){editing=id;error=nil}
                        if !required {
                            Button("Remove",role:.destructive){draft.edits[id]="";editing=nil;error=nil}
                        }
                    } label:{
                        Image(systemName:"ellipsis.circle").font(.system(size:15)).frame(width:24,height:19)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Manage "+label)
                }else if !required {
                    Button("Add"){editing=id;error=nil}.accessibilityLabel("Add "+label)
                }
            }.buttonStyle(.borderless).controlSize(.small)
            if show {
                SecureField(hint,text:Binding(get:{draft.edits[id] ?? ""},set:{value in
                    draft.edits[id]=value.isEmpty ? nil:value;error=nil
                })).accessibilityLabel(hint).textFieldStyle(.roundedBorder)
            }else if existing && changed && !present {
                Text("Removed when you save").settingNote()
            }
        }.padding(.horizontal,12).padding(.vertical,10)
    }
    private var primary:some View {
        VStack(alignment:.leading,spacing:9) {
            if hasInvite {
                Picker("Access method",selection:$draft.inviteMode){
                    Text("Invite code").tag(true);Text("Personal keys").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
                .onChange(of:draft.inviteMode){_,_ in
                    error=nil;editing=nil
                    for field in [AccessDraft.Field.invite,.ark,.jev] {draft.edits[field]=nil}
                }
            }
            if draft.inviteMode {
                field(.invite,saved?.invite==nil ? "Invite code":"Invite active","32-character code",required:true).settingsCard()
                if saved?.invite==nil {
                    Link("Request an invite ↗",destination:URL(string:"mailto:zhiyugege@gmail.com?subject=FlashDive%20invite")!).font(.caption)
                }
            }else{
                VStack(spacing:0) {
                    field(.ark,"DeepSeek · Ark","Primary Ark API key",required:true);Divider()
                    field(.jev,"Jev · TypeSafe (optional)","Jev API key (optional)")
                }.settingsCard()
            }
            if let saved,draft.inviteMode != (saved.invite != nil) {
                Text("Saving replaces your current access. Optional keys stay in Keychain.").settingNote()
            }
        }
    }
    private var options:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Optional keys").font(.subheadline.weight(.semibold))
            VStack(spacing:0){
                field(.second,"Second Ark key","Second Ark API key");Divider()
                field(.speech,"Doubao Speech","Volcengine Speech API key")
            }.settingsCard()
            if draft.edits[.speech]?.clean.isEmpty==false {
                Text("Choose Doubao in Live Voice after saving.").settingNote()
            }
            if hasSecond || hasJev {
                VStack(alignment:.leading,spacing:10) {
                    if hasSecond {
                        HStack {
                            Text("Enhanced Planning").fontWeight(.medium);Spacer()
                            Toggle("Enhanced Planning",isOn:Binding(get:{draft.enhanced},set:{draft.setEnhanced($0)})).labelsHidden()
                        }
                        Text(draft.enhanced && !draft.headings ?
                             "Control labels only. Re-enabling adds headings and groups." :
                             "Sends controls, headings and action context to a second Ark key. May double requests.").settingNote()
                    }
                    if hasSecond && hasJev {Divider()}
                    if hasJev {
                        HStack {
                            Text("Click recovery").fontWeight(.medium);Spacer()
                            Toggle("Click recovery",isOn:$draft.recovery).labelsHidden()
                        }
                        Text("If navigation fails with no alternative, Jev receives the window image, command and click details.").settingNote()
                    }
                }.toggleStyle(.switch).controlSize(.small).padding(12).settingsCard()
            }
            Text("Visual tasks send the target window, command and recent context to DeepSeek via Ark. Transfers can include text from another app.").settingNote()
        }
    }
    var body:some View {
        VStack(spacing:10) {
            PaneBody {
                VStack(alignment:.leading,spacing:13) {
                    primary
                    options
                }
            }
            if locked {Text("Stop Live Voice and the current task to edit access.").settingNote()}
            if let issue=error ?? s.keychainError {
                Text(issue).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack {
                if saved != nil {
                    Button("Forget all",role:.destructive){confirmForget=true}.buttonStyle(.plain).foregroundStyle(.red)
                        .confirmationDialog("Remove saved access and all API keys?",isPresented:$confirmForget){
                            Button("Forget all keys",role:.destructive){
                                s.forgetProviderKeys()
                                if s.storedKeys==nil {done()}
                            }
                            Button("Cancel",role:.cancel){}
                        } message:{Text("This removes your invite and personal, secondary and speech keys from this Mac.")}
                }
                Spacer()
                Label("Keychain",systemImage:"lock").settingNote()
                Button("Save"){
                    do {try s.saveAccess(draft);done()}
                    catch let issue {error=issue.localizedDescription}
                }.buttonStyle(.borderedProminent).disabled(draft==s.accessDraft)
            }.controlSize(.small)
        }.disabled(locked)
    }
}
