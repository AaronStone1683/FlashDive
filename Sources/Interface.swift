import SwiftUI
import AppKit

extension Color {
    init(rgb n:Int) {self.init(.sRGB,red:Double(n>>16)/255,green:Double(n>>8&255)/255,blue:Double(n&255)/255)}
}
let sea=Color(rgb:0x38d8cd)
let line=Color.secondary.opacity(0.14)
let dim=Color.secondary
let ocean=Color(rgb:0x1768ef)
let fullSize=NSSize(width:800,height:610)
let miniSize=NSSize(width:566,height:122)
func asset(_ name:String)->Image {
    Image(nsImage:NSImage(contentsOf:Bundle.main.url(forResource:name,withExtension:"png")!)!)
}
struct Tile:ButtonStyle {
    var primary=false
    var stop=false
    @Environment(\.isEnabled) var enabled
    @Environment(\.colorScheme) var style
    func makeBody(configuration c:Configuration)->some View {
        let base=Color.primary.opacity(style == .dark ? 0.10:0.055)
        let colors=stop ? [Color.red,Color.red]:primary ? [Color(rgb:0x398aff),Color(rgb:0x1753ea)]:[base,base]
        return c.label.font(.system(size:13,weight:.medium)).foregroundStyle(primary || stop ? Color.white:Color.primary)
            .padding(.horizontal,14).frame(height:34)
            .background(LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing),in:Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(primary ? 0.17:0.03)))
            .shadow(color:primary ? ocean.opacity(0.22):.clear,radius:4,y:2)
            .opacity(!enabled ? 0.54:c.isPressed ? 0.7:1)
            .scaleEffect(c.isPressed ? 0.97:1)
    }
}
struct CircleButton:ButtonStyle{
    @State var hover=false
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration c:Configuration)->some View{
        c.label.font(.system(size:15,weight:.medium)).frame(width:32,height:32).contentShape(Circle()).background(Color.primary.opacity(c.isPressed ? 0.14:hover ? 0.08:0),in:Circle()).opacity(enabled ? 1:0.5).onHover{hover=$0}
    }
}
extension View {
    func panel(_ gap:CGFloat=16)->some View {padding(gap).modifier(Pane())}
}
struct Pane:ViewModifier {
    @Environment(\.colorScheme) var scheme
    func body(content:Content)->some View {
        content.background(scheme == .dark ? Color(rgb:0x1d2536):.white,in:RoundedRectangle(cornerRadius:18))
        .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(Color.primary.opacity(0.045)))
        .shadow(color:Color.black.opacity(0.035),radius:6,y:2)
    }
}
struct Grip:NSViewRepresentable{
    class Drag:NSView{
        override func mouseDown(with event:NSEvent){window?.performDrag(with:event)}
    }
    func makeNSView(context:Context)->NSView{Drag()}
    func updateNSView(_ v:NSView,context:Context){}
}
struct Bar:View {
    @ObservedObject var s:Session
    @ObservedObject var trial:Trial
    var body:some View{
        HStack(spacing:12){
            if s.page==1 {
                Button{s.showHome(true)}label:{Label("首页",systemImage:"chevron.left").fontWeight(.medium)}.buttonStyle(.plain).disabled(s.busy)
            }
            if s.page != 1 {
                Button{s.page=1;s.refresh()}label:{Label("控制台",systemImage:"chevron.left").fontWeight(.medium)}.buttonStyle(.plain).disabled(trial.running || s.busy)
            }
            Spacer()
            HStack(spacing:4) {
                Button{s.dark.toggle()}label:{Image(systemName:s.dark ? "sun.max":"moon")}.help(s.dark ? "日间":"夜间").accessibilityLabel("切换外观")
                Button{s.page=s.page==0 ? 1:0}label:{Image(systemName:"scope").foregroundStyle(s.page==0 ? ocean:.primary)}.help("测试场").accessibilityLabel("测试场").disabled(trial.running || s.busy)
                Button{s.page=s.page==2 ? 1:2;s.refresh()}label:{Image(systemName:"gearshape").foregroundStyle(s.page==2 ? ocean:.primary)}.help("设置").accessibilityLabel("设置").disabled(trial.running || s.busy)
                Divider().frame(height:14).padding(.horizontal,3)
                Button{s.page=1;Console(s:s).resize()}label:{Image(systemName:"arrow.down.right.and.arrow.up.left")}.help("悬浮条   ⌘⇧M").accessibilityLabel("悬浮").disabled(trial.running || s.busy).keyboardShortcut("m",modifiers:[.command,.shift])
            }.buttonStyle(CircleButton()).padding(3).background(.thinMaterial,in:Capsule()).overlay(Capsule().strokeBorder(.white.opacity(s.dark ? 0.12:0.48)))
        }.padding(.leading,92).padding(.trailing,19).frame(height:56).background(Grip())
    }
}
struct TargetChoice:View {
    @ObservedObject var s:Session
    @State var query=""
    var body:some View{
        Button{ s.refresh();query="";s.choosingApp.toggle() }label:{
            HStack(spacing:7){
                if let icon=s.target?.icon {Image(nsImage:icon).resizable().frame(width:18,height:18)}
                else{Image(systemName:"macwindow")}
                Text(s.targetLabel).lineLimit(1)
                Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold))
            }.font(.system(size:13,weight:.medium)).padding(.horizontal,11).frame(height:31).background(Color.secondary.opacity(0.095),in:Capsule())
        }.buttonStyle(.plain).disabled(s.busy).help("指定要操作的应用")
        .popover(isPresented:$s.choosingApp,arrowEdge:.bottom){
            VStack(spacing:6){
                HStack{
                    Image(systemName:"magnifyingglass").foregroundColor(.secondary)
                    TextField("查找运行中的应用",text:$query).onAppear{query=""}.textFieldStyle(.plain)
                    Button{s.refresh()}label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.plain).help("刷新")
                }.padding(7)
                Divider()
                ScrollView{
                    LazyVStack(spacing:2){
                        if query.isEmpty {row(nil)}
                        ForEach(s.apps.filter{query.isEmpty || ($0.localizedName ?? "").localizedCaseInsensitiveContains(query)},id:\.processIdentifier){a in row(a)}
                    }
                }
            }.padding(9).frame(width:255,height:280)
        }
    }
    func row(_ app:NSRunningApplication?)->some View{
        let pid=app?.processIdentifier ?? 0
        return Button{
            s.selected=pid;s.choosingApp=false
        }label:{
            HStack(spacing:8){
                if let icon=app?.icon{Image(nsImage:icon).resizable().frame(width:21,height:21)}
                else{Image(systemName:"macwindow").frame(width:21,height:21)}
                Text(app?.localizedName ?? (s.axMode ? "从指令识别应用":"不指定应用")).lineLimit(1)
                Spacer()
                if s.selected==pid {Image(systemName:"checkmark").foregroundStyle(s.dark ? .cyan:ocean)}
            }.padding(.horizontal,8).frame(height:33).contentShape(Rectangle())
            .background(s.selected==pid ? ocean.opacity(0.11):Color.clear,in:RoundedRectangle(cornerRadius:8))
        }.buttonStyle(.plain)
    }
}
struct Composer:View {
    @ObservedObject var s:Session
    @FocusState private var editing:Bool
    var badModel:Bool{!s.codex && s.key.clean.isEmpty && !s.url.contains("localhost") && !s.url.contains("127.0.0.1")}
    var blocked:Bool{s.busy || s.text.clean.isEmpty}
    var controls:some View {
        HStack(spacing:s.compact ? 6:10){
            if s.axMode || s.coordinateMode || s.chromeRoute {
                TargetChoice(s:s)
                if s.appVision && !s.compact {Label("纯视觉",systemImage:"viewfinder").font(.callout).foregroundStyle(.secondary)}
                if !s.appVision && !s.compact && s.ark && (s.axMode || s.chromeRoute) {
                    Toggle("窗口画面",isOn:$s.windowVision).toggleStyle(.switch).controlSize(.small)
                        .fixedSize().disabled(s.busy || !s.hasDiveKey || s.text.clean.isEmpty || (!s.chromeRoute && s.secondPID != 0))
                        .help("连续采集一个窗口，按需向所选服务发送关键帧。请先检查窗口内隐私信息。任务结束后自动关闭。")
                }
                if !s.appVision && !s.compact && !s.chromeRoute {
                    Toggle("推理",isOn:$s.clickReasoning).toggleStyle(.switch).controlSize(.small)
                        .fixedSize().disabled(s.busy).help("筛选、比较和排序时建议开启。会增加规划时间与用量，切换后需重新规划。")
                }
                if !s.chromeRoute {Button{s.axMode=false;s.coordinateMode=false}label:{Image(systemName:"xmark.circle")}.buttonStyle(CircleButton()).disabled(s.busy).help("返回快捷指令")}
            } else if let plan=s.desktop {
                Label(s.compact ? "本机任务":s.plannedSeconds==nil ? "本机执行":"请审核计划",systemImage:"macwindow.on.rectangle")
                    .foregroundStyle(s.dark ? .cyan:ocean).font(.system(size:13,weight:.medium))
                    .help(plan.route)
            } else {
            TargetChoice(s:s)
            if !s.navigation {Button{s.includeFrame.toggle()}label:{Image(systemName:s.includeFrame ? "photo.fill":"photo").foregroundColor(s.includeFrame ? ocean:.secondary)}.buttonStyle(CircleButton()).disabled(s.busy).help(s.includeFrame ? "取消附图":"规划时发送目标窗口截图").accessibilityLabel("规划时附图")}
            }
            if !s.axMode && !s.coordinateMode && !s.original.isEmpty {Button{s.text=s.original;s.original=""}label:{Image(systemName:"arrow.uturn.backward")}.buttonStyle(CircleButton()).disabled(s.busy).help("还原原始指令")}
            Spacer(minLength:2)
            if s.running {
                ProgressView().controlSize(.small)
                Button{s.cancel(reason:"已点击停止，剩余动作已取消")}label:{Label("停止",systemImage:"stop.fill")}.buttonStyle(Tile(stop:true))
            }else{
                if s.chromeRoute {
                    Button{s.startChrome()}label:{
                        Label(s.windowVision ? "视觉操作":"Chrome 浏览",systemImage:s.windowVision ? "viewfinder":"globe")
                    }.buttonStyle(Tile(primary:true)).disabled(blocked)
                    .keyboardShortcut(.return,modifiers:.command).help("使用新的 Chrome 窗口打开网站，核对结果后完成。")
                } else if s.appVision {
                    let next=s.visionNext
                    Button{
                        switch next {
                        case .expand:Console(s:s).resize()
                        case .instruction:editing=true
                        case .launch:s.startDive()
                        case .load:s.loadLocalArk()
                        case .model,.access:s.refresh();if next == .access || s.diveModel == .ark {s.page=2}else if s.diveModel == .local {s.status(CodexBridge.missing,true)}else{s.showAstra=true}
                        case .run:s.startDive()
                        }
                    }label:{
                        Label(next == .model && s.diveModel == .local ? "检查本机接口":next == .model && s.diveModel == .astra ? "配置 Astra":next.rawValue,systemImage:next.icon)
                    }.buttonStyle(Tile(primary:true)).disabled(s.busy)
                    .keyboardShortcut(.return,modifiers:.command).help(s.visionHint)
                } else if s.coordinateMode {
                    Button{s.startClicks()}label:{
                        Label(s.clickQueue.map{"执行 \($0.points.count) 次点击"} ?? "坐标规划",systemImage:s.clickQueue==nil ? "scope":"play.fill")
                    }.buttonStyle(Tile(primary:true)).disabled(blocked || (badModel && s.clickQueue==nil) || !s.ark || s.target==nil || (s.compact && s.clickQueue != nil))
                    .keyboardShortcut(.return,modifiers:.command).help("发送目标、按钮名称和坐标给方舟。请在大窗口审核后执行。")
                } else if s.navigation {
                    Button{s.startNavigation()}label:{Label("窗口导航",systemImage:"point.3.connected.trianglepath.dotted")}
                        .buttonStyle(Tile(primary:true)).disabled(blocked).keyboardShortcut(.return,modifiers:.command)
                } else if let plan=s.desktop {
                    Button{s.startDesktop()}label:{
                        Label("执行任务",systemImage:"play.fill")
                    }.buttonStyle(Tile(primary:true)).disabled(blocked).keyboardShortcut(.return,modifiers:.command)
                     .help(plan.route+" · "+plan.disclosure)
                } else {
                if s.asksForResult && s.ark {
                    Label("Safari + DeepSeek",systemImage:"bolt.horizontal").font(.caption).foregroundStyle(.secondary)
                    Button{s.startAgent()}label:{Label("并行浏览",systemImage:"bolt.fill")}
                        .buttonStyle(Tile(primary:true)).disabled(blocked).keyboardShortcut(.return,modifiers:.command)
                        .help("同时开始搜索和方舟目标分析，会发送搜索目标及必要的候选摘要，可能消耗额度。")
                } else {
                if s.supportsBrowsing {
                    Button{s.startAgent()}label:{
                        if s.compact {Image(systemName:"globe")} else {Label("自主浏览",systemImage:"globe")}
                    }.buttonStyle(Tile()).disabled(blocked).accessibilityLabel("自主浏览").help("用 Safari 搜索或按顺序访问站内栏目。向 \(s.provider) 发送指令、页面标题、候选链接名称和域名，消耗接口额度。")
                }
                Button{s.run(plan:true)}label:{
                    Label(s.includeFrame ? "附图规划":s.codex ? "Terra 规划":"AI 规划",systemImage:"sparkles")
                }.buttonStyle(Tile()).disabled(blocked || badModel).help("发送至所选模型生成步骤，审核后再运行")
                Button{if s.webGoal {s.startAgent(quick:true)} else {s.run()}}label:{HStack(spacing:6){Text(s.webGoal ? "快速浏览":"运行");Image(systemName:s.webGoal ? "bolt.fill":"arrow.up").fontWeight(.bold)}}
                    .buttonStyle(Tile(primary:true)).disabled(blocked).keyboardShortcut(.return,modifiers:.command).help(s.webGoal ? "本地规则选择链接，使用 Safari 和百度搜索，不调用模型":"运行本地指令")
                }
                }
            }
        }
    }
    var body:some View{
        VStack(spacing:s.compact ? 8:12){
            HStack(alignment:.top,spacing:10){
                if s.compact {asset(s.dark ? "WhiteMark":"Mark").resizable().scaledToFit().frame(width:32,height:30).overlay(Grip()).help("拖动悬浮条")}
                TextField(s.axMode ? "直接输入指令，例如「打开企微的设置」":"想让电脑做什么？",text:$s.text,axis:.vertical)
                    .lineLimit(s.compact ? 1...1:2...3).textFieldStyle(.plain).font(.system(size:s.compact ? 16:19)).focused($editing).padding(.top,4).disabled(s.running)
                    .onChange(of:s.text){_,_ in if !s.busy && s.plannedSeconds==nil && s.clickQueue==nil {s.status(Session.prompt)}}
                if !s.text.isEmpty && !s.busy {
                    Button{s.text="";s.original="";s.status(Session.prompt);editing=true}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}.buttonStyle(.plain).padding(.top,6).help("清空指令")
                }
                if s.compact {
                    Button{Console(s:s).resize()}label:{Image(systemName:"arrow.up.left.and.arrow.down.right")}.buttonStyle(CircleButton()).help("展开   ⌘⇧M").accessibilityLabel("展开").keyboardShortcut("m",modifiers:[.command,.shift])
                }
            }
            controls
            if s.compact && s.axMode && !s.running {
                Text("请展开窗口，确认本次操作范围。").font(.system(size:11))
            } else if s.compact && s.clickQueue != nil {
                Text("请展开窗口，核对整批点击后再执行。").font(.system(size:11))
            } else if s.compact && s.note==Session.prompt,let plan=s.desktop {
                Text(plan.route+" · "+plan.disclosure).font(.system(size:11)).lineLimit(1).help(plan.route)
            } else if s.compact && s.note != Session.prompt {
                Text(s.note).font(.system(size:11)).foregroundColor(s.alert ? .orange:.secondary).lineLimit(1).help(s.note).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.frame(maxHeight:s.compact ? .infinity:nil).padding(.horizontal,s.compact ? 14:19).padding(.vertical,s.compact ? 10:16)
        .background(s.dark ? Color(rgb:0x182236).opacity(0.97):Color.white.opacity(0.97),in:RoundedRectangle(cornerRadius:23))
        .overlay(RoundedRectangle(cornerRadius:23).strokeBorder(editing ? ocean.opacity(0.42):Color.white.opacity(s.dark ? 0.18:0.9),lineWidth:1.2))
        .shadow(color:Color(rgb:0x0b3a83).opacity(s.compact ? 0:0.12),radius:20,y:9)
        .shadow(color:Color.black.opacity(s.compact ? 0:0.055),radius:3,y:2)
    }
}
struct Example:View {
    let icon:String
    let tint:Color
    let title:String
    let detail:String
    let action:()->Void
    @State var hover=false
    var body:some View {
        Button(action:action){
            HStack(spacing:12){
                Image(systemName:icon).font(.system(size:16,weight:.medium)).foregroundStyle(tint).frame(width:33,height:33).background(tint.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
                Text(title).font(.system(size:14,weight:.medium))
                Spacer()
                Text(detail).font(.system(size:12)).foregroundStyle(.secondary)
                Image(systemName:"arrow.up.left").foregroundStyle(hover ? ocean:.secondary)
            }.padding(.horizontal,14).frame(height:51).background(hover ? ocean.opacity(0.07):.clear,in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}
    }
}
struct Console:View {
    @ObservedObject var s:Session
    @State private var desktopExamples=false
    var body:some View {
        if s.compact {Composer(s:s)}
        else {
            VStack(spacing:0){
                HStack(spacing:11) {
                    asset(s.dark ? "WhiteMark":"Mark").resizable().scaledToFit().frame(width:55,height:51).shadow(color:.blue.opacity(0.14),radius:3,y:3)
                    Text("Glide").font(.system(size:39,weight:.bold,design:.rounded)).tracking(-1.25)
                        .foregroundColor(s.dark ? .white:Color(rgb:0x0b254f))
                }.frame(height:96).frame(maxWidth:.infinity).background(Grip())
                Composer(s:s).padding(.top,14)
                HStack(spacing:6) {
                    if s.note != Session.prompt {
                        Image(systemName:s.alert ? "exclamationmark.circle.fill":s.busy ? "waveform":"checkmark.circle.fill").foregroundStyle(s.alert ? .orange:Color(rgb:0x10b689))
                        Text(s.note).lineLimit(2).help(s.note)
                    }else{
                        if s.chromeRoute {
                            Text(s.windowVision ? "仅将新建 Chrome 窗口（含工具栏）关键帧发给方舟。模型定位并操作搜索框，移动鼠标可接管。":s.ark && !s.key.clean.isEmpty ? "由 DeepSeek 解析指令，打开独立 Chrome 窗口，核对网址和标题。默认不附图。":"本机解析网站和搜索词，在新建的 Chrome 窗口操作。")
                        } else if s.launchOnly {
                            Text("仅在本机打开应用，不发送指令或窗口画面。")
                        } else if s.axMode {
                            Text("指令、动作记录和目标窗口截图将发给 "+s.diveModel.service+"。按 Esc 停止。")
                        } else if s.coordinateMode {
                            Text("选择目标应用，向方舟发送指令、按钮文字和坐标。点击前请核对整批动作。")
                        } else if let plan=s.desktop {
                            Image(systemName:"arrow.triangle.branch").foregroundColor(ocean)
                            Text(plan.route+" · "+plan.disclosure).lineLimit(2)
                        } else if s.navigation {
                            Text("选择目标应用。仅在同一窗口点击列出的按钮，看到目标即停。"+(s.ark && !s.key.clean.isEmpty ? "方舟可能提前分析目标和按钮名称，消耗额度。":"多选时暂停，请缩小范围。"))
                        } else if s.asksForResult {
                            Text(s.ark ? "Safari 搜索时，DeepSeek 同步分析目标。必要时发送候选标题及域名，消耗方舟额度。仅打开候选网页。":"搜索并选择结果请切换到方舟。")
                        } else if s.supportsBrowsing {
                            Text(s.ark && s.key.clean.isEmpty ? "快速浏览无需密钥。使用 DeepSeek 自主浏览前，请在设置中填写方舟 API Key。":"自主浏览按需发送指令和候选摘要给 "+s.provider+"。快速浏览只在本地选链接。")
                        } else {Text(s.includeFrame ? "规划时会发送所选窗口截图":"用自然语言描述任务，或直接运行下方指令")}
                    }
                    Spacer()
                    if s.plannedSeconds != nil && s.desktop==nil {Text("请核对后运行").foregroundColor(s.dark ? .cyan:ocean)}
                }.font(.system(size:12)).foregroundColor(s.dark ? Color(rgb:0xbcc8e0):Color(rgb:0x485a76)).padding(.horizontal,5).frame(height:42)
                HStack(spacing:18){
                    if s.ark {
                        Button{
                            if !s.axMode {s.axMode=true}
                            s.appVision=true;desktopExamples=false;s.refresh()
                            if !s.key.clean.isEmpty {s.preconnect()}
                        }label:{
                            Label("纯视觉操作",systemImage:"viewfinder").font(.system(size:14,weight:s.appVision ? .semibold:.regular))
                                .foregroundStyle(s.appVision ? (s.dark ? .cyan:ocean):Color.secondary)
                        }.buttonStyle(.plain).disabled(s.busy)
                    }
                    tab("快捷指令",false)
                    Button{if s.axMode {s.axMode=false};if s.coordinateMode {s.coordinateMode=false};desktopExamples=true;s.history=false}label:{
                        Text("桌面任务").font(.system(size:14,weight:desktopExamples && !s.history ? .semibold:.regular))
                        .foregroundStyle(desktopExamples && !s.history ? Color.primary:.secondary)
                    }.buttonStyle(.plain).disabled(s.busy)
                    tab("执行记录",true).disabled(s.clickQueue != nil)
                    Spacer()
                    if s.history && !s.rows.isEmpty && !s.busy {Button("清空"){s.rows=[];s.history=false}.buttonStyle(.plain).foregroundStyle(.secondary)}
                }.frame(height:38).padding(.horizontal,4)
                Group{
                    if s.chromeRoute && !s.history {
                        VStack(alignment:.leading,spacing:12){
                            Label("Google Chrome · 新窗口",systemImage:"macwindow.badge.plus").font(.headline)
                            Text(s.windowVision ? "DeepSeek 逐帧操作网页搜索框。输入与原词一致后才按回车。":"输入公开网址和搜索词。优先读取网页搜索框，必要时使用站点查询网址。").font(.callout)
                            Text(s.windowVision ? "仅操作当前任务窗口。按 Esc 可随时停止。":"可开启窗口画面，让 DeepSeek 看图操作搜索框。").font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,18)
                    } else if s.appVision && !s.history {
                        VisionScope(s:s)
                    } else if s.coordinateMode && !s.history {
                        if let queue=s.clickQueue {
                            ScrollView {
                                VStack(spacing:0) {
                                    ForEach(queue.points.indices,id:\.self){i in
                                        HStack(spacing:14) {
                                            Text(String(i+1)).foregroundStyle(.secondary)
                                            Text(queue.titles[i])
                                            Spacer()
                                            Text(queue.points[i].line).font(.system(size:14,design:.monospaced)).foregroundStyle(s.dark ? .cyan:ocean)
                                        }.padding(.horizontal,18).frame(minHeight:30)
                                        Divider().padding(.horizontal,16)
                                    }
                                }
                            }
                        } else {
                            VStack(spacing:12){
                                Image(systemName:"scope").font(.title).foregroundStyle(ocean)
                                Text(s.clickReasoning ? "推理已开启，适合需要筛选或排序的任务":"直接描述点击顺序，筛选或排序时建议开启推理").font(.headline)
                                Text("仅限当前窗口的原生按钮 · 每批最多 8 次 · 不发送截图").font(.callout).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                        }
                    } else if s.history {
                        if s.rows.isEmpty{
                            VStack(spacing:12){Image(systemName:"clock").font(.system(size:22));Text("暂无执行记录")}.foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
                        }else{
                            ScrollView {
                                LazyVStack(spacing:0){
                                    ForEach(s.rows){r in
                                        HStack(spacing:10){
                                            if r.pending {
                                                ProgressView().controlSize(.small)
                                            }else{
                                                Image(systemName:r.bad ? "exclamationmark.circle":"checkmark.circle").foregroundColor(r.bad ? .orange:.green)
                                            }
                                            Text(r.title).lineLimit(2)
                                            Spacer()
                                            Text(r.detail).font(.system(size:12,design:.monospaced)).foregroundStyle(.secondary)
                                        }.frame(minHeight:40).padding(.horizontal,12)
                                    }
                                }
                            }
                        }
                    } else if desktopExamples {
                        ScrollView {
                        VStack(spacing:0) {
                            Example(icon:"arrow.triangle.2.circlepath",tint:ocean,title:"体验窗口变化与自动纠错",detail:"独立窗口 · 模拟慢决策"){s.startNavigation(demo:true)}
                            Divider().padding(.leading,59)
                            Example(icon:"scope",tint:Color(rgb:0x11af92),title:"在选定应用中导航到目标按钮",detail:"填写允许点击的按钮"){put(NavigationGoal.example)}
                            Divider().padding(.leading,59)
                            Example(icon:"doc.text.magnifyingglass",tint:ocean,title:"把下载中最近修改的三个 PDF 文件名整理到文本编辑",detail:"只读名称和修改时间"){put(DesktopPlan.recentExample)}
                            Divider().padding(.leading,59)
                            Example(icon:"list.number",tint:.orange,title:"按时间取文件名，编号后保存到 TXT",detail:"可编辑的组合流程"){put(DesktopPlan.workflowExample)}
                            Divider().padding(.leading,59)
                            Example(icon:"display",tint:Color(rgb:0x11af92),title:"打开系统设置，找到显示器设置页面",detail:"只定位"){put("打开系统设置，找到显示器设置页面")}
                            Divider().padding(.leading,59)
                            Example(icon:"folder",tint:ocean,title:"计算并保存，选中文件后抄录文件名",detail:"计算器 → 访达 → 文本编辑"){put(DesktopPlan.chain)}
                            Divider().padding(.leading,59)
                            Example(icon:"doc.on.doc",tint:.orange,title:"把访达选中的文件名整理到文本编辑",detail:"新建草稿"){put("把访达选中的文件名整理到文本编辑")}
                            Divider().padding(.leading,59)
                            Example(icon:"note.text",tint:Color(rgb:0x11af92),title:"把网页链接写入新备忘录",detail:"Safari → 备忘录"){put("打开 python.org，进入社区，把链接写入新备忘录")}
                        }.disabled(s.busy)
                        }
                    }else{
                        VStack(spacing:0){
                            if s.supportsBrowsing {Example(icon:"safari",tint:Color(rgb:0x2187f7),title:"搜索 DeepSeek，找到官网 API 文档",detail:"自主浏览"){put(WebAgent.sample)}} else {Example(icon:"safari",tint:Color(rgb:0x2187f7),title:"打开 Safari，聚焦地址栏",detail:"两步指令"){put("打开 Safari；按 地址栏")}}
                            Divider().padding(.leading,59)
                            Example(icon:"plus.forwardslash.minus",tint:.orange,title:"打开计算器",detail:"本地运行"){put("打开 计算器")}
                            Divider().padding(.leading,59)
                            if s.supportsBrowsing {
                                Example(icon:"arrow.triangle.branch",tint:Color(rgb:0x11af92),title:"打开 python.org，进入社区，再找活动",detail:"多步浏览"){put("打开 python.org，进入社区，再找到活动")}
                            } else {
                                Example(icon:"viewfinder",tint:Color(rgb:0x11af92),title:"在窗口中定位「设置」",detail:"选择应用后运行"){put("定位 设置")}
                            }
                        }.disabled(s.busy)
                    }
                }.frame(height:155).panel(6)
                Spacer(minLength:5)
                HStack(spacing:6){
                    Button{s.page=2;s.refresh()}label:{
                        HStack(spacing:6){
                            Image(systemName:"cpu")
                            Text(s.axMode ? s.diveModel.rawValue:s.ark ? Ark.label:s.codex ? "GPT-6.1 Terra":s.model).lineLimit(1)
                            Image(systemName:"chevron.down").font(.system(size:9))
                        }
                    }.buttonStyle(.plain).disabled(s.busy)
                    Spacer()
                    if !s.capture || !s.assist {
                        Button{s.page=2;s.refresh()}label:{Label("检查权限",systemImage:"hand.raised")}.buttonStyle(.plain).disabled(s.busy)
                        Divider().frame(height:12).padding(.horizontal,4)
                    }
                    Text(s.chromeRoute ? "Chrome     Esc  停止":s.appVision ? "视觉操作     Esc  停止":s.coordinateMode ? "坐标队列     Esc  停止":s.navigation ? "⌘ ↩  窗口导航     Esc  停止":s.desktop != nil ? "⌘ ↩  执行任务     Esc  停止":s.asksForResult && s.ark ? "⌘ ↩  并行浏览     Esc  停止":s.webGoal ? "⌘ ↩  快速浏览     Esc  停止":"⌘ ↩  运行     Esc  停止")
                }.font(.system(size:12)).foregroundStyle(.secondary).padding(.horizontal,5).padding(.bottom,22)
            }.padding(.horizontal,68)
        }
    }
    func tab(_ title:String,_ selected:Bool)->some View {
        let on=s.history==selected && (selected || (!desktopExamples && !s.axMode && !s.coordinateMode))
        return Button{if !selected && s.axMode {s.axMode=false};if !selected && s.coordinateMode {s.coordinateMode=false};desktopExamples=false;s.history=selected}label:{Text(title).font(.system(size:14,weight:on ? .semibold:.regular)).foregroundStyle(on ? Color.primary:.secondary)}.buttonStyle(.plain).disabled(s.busy)
    }
    func put(_ text:String){s.text=text;s.original="";s.status(Session.prompt)}
    func resize(){
        guard let w=s.window else{return}
        let screen=w.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
        s.compact.toggle()
        for k in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton]{w.standardWindowButton(k)?.isHidden=s.compact}
        w.level=s.compact ? .floating:.normal
        let size=s.compact ? miniSize:fullSize
        let x=min(max(screen.minX,w.frame.midX-size.width/2),screen.maxX-size.width)
        let y=min(max(screen.minY,w.frame.maxY-size.height),screen.maxY-size.height)
        w.setFrame(NSRect(origin:NSPoint(x:x,y:y),size:size),display:true)
        w.invalidateShadow()
    }
}
struct Root:View {
    @ObservedObject var s:Session
    @ObservedObject var trial:Trial
    var body:some View{
        ZStack(alignment:.top) {
            if s.simpleHome && s.page==1 && !s.compact {
                Home(s:s)
            }else if s.compact {
                Console(s:s).frame(maxWidth:.infinity,maxHeight:.infinity).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:23)).clipShape(RoundedRectangle(cornerRadius:23))
            }else{
                Color(rgb:s.dark ? 0x101521:0xf6f8fc)
                asset(s.dark ? "Night":"Day").resizable().frame(width:800,height:340).opacity(s.page==1 ? 1:0.24).allowsHitTesting(false)
                VStack(spacing:0){
                    Bar(s:s,trial:trial)
                    switch s.page{
                    case 0:LabView(s:s,trial:trial).padding(.horizontal,34).padding(.top,6).padding(.bottom,20)
                    case 2:ConfigView(s:s).padding(.horizontal,38).padding(.top,6).padding(.bottom,20)
                    default:Console(s:s)
                    }
                }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).ignoresSafeArea()
        .environment(\.colorScheme,s.dark ? .dark:.light).tint(ocean)
        .onChange(of:s.dark){_,night in s.window?.appearance=NSAppearance(named:night ? .darkAqua:.aqua)}
    }
}

struct LabView:View {
    @ObservedObject var s:Session
    @State var confirm=false
    @ObservedObject var trial:Trial
    @State var failed=""
    func metric(_ caption:String,_ value:String,_ units:String)->some View {
        VStack(alignment:.leading,spacing:5) {
            Text(caption).foregroundColor(dim).font(.system(size:12))
            HStack(alignment:.firstTextBaseline,spacing:5){
                Text(value).font(.system(size:26,weight:.medium,design:.rounded)).monospacedDigit()
                Text(units).foregroundColor(dim)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            HStack {
                Text("视觉反应测试").font(.system(size:23,weight:.semibold))
                Spacer()
                Button{confirm=true}label:{Label("跨窗口实测",systemImage:"macwindow.on.rectangle")}.buttonStyle(Tile()).disabled(s.running || trial.running).alert("启动独立测试窗口？",isPresented:$confirm){
                    Button("取消",role:.cancel){}
                    Button("开始"){failed="";trial.cross=true;trial.rows=[];trial.board?.resetPath();s.crossTest()}
                } message:{Text("将识别随机移动的 5 个中文按钮并发送真实鼠标点击。请保持窗口可见，按 Esc 可停止。结果显示在下方及控制台。")}
                Button{save() }label:{Label("导出 CSV",systemImage:"square.and.arrow.up")}.buttonStyle(Tile()).disabled(trial.running || trial.rows.isEmpty)
            }
            HStack(alignment:.center,spacing:18) {
                metric("命中",String(trial.rows.filter{$0.hit}.count),"/ \(trial.total)")
                metric("中位延迟",trial.percent(0.50),"ms")
                metric("P95 延迟",trial.percent(0.95),"ms")
                VStack(alignment:.leading){
                    Text("每次响应").font(.system(size:12)).foregroundColor(dim)
                    HStack(alignment:.bottom,spacing:4) {
                        ForEach(0..<trial.total,id:\.self){i in
                            Capsule().fill(i<trial.rows.count ? (trial.rows[i].hit ? ocean:Color.red):line)
                                .frame(width:7,height:height(i))
                        }
                    }.frame(height:30,alignment:.bottom)
                }
            }.panel()
            if trial.cross && !trial.rows.isEmpty {
                VStack(spacing:12){
                    ForEach(trial.rows){r in
                        HStack(spacing:14){
                            Text(["开始体验","继续前进","查看详情","确认选择","完成测试"][r.id-1])
                            GeometryReader { geo in
                                let bar=geo.size.width*r.delay/(trial.rows.map{$0.delay}.max() ?? 1)
                                Capsule().fill(line)
                                Capsule().fill(r.id==1 ? Color.orange:ocean).frame(width:bar)
                            }.frame(height:7)
                            Text(String(format:"%.1f ms",r.delay)).font(.system(size:13,design:.monospaced)).frame(width:98,alignment:.trailing)
                        }
                    }
                }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity).panel()
            }
            FieldBoard(trial:trial).frame(maxWidth:.infinity,maxHeight:.infinity).clipShape(RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(line)).frame(height:trial.cross && !trial.rows.isEmpty ? 0:nil).opacity(trial.cross && !trial.rows.isEmpty ? 0:1)
            HStack(spacing:10) {
                Image(systemName:"scope").foregroundColor(ocean)
                Text(trial.cross ? s.note : (failed.isEmpty ? trial.message:failed)).lineLimit(2).foregroundColor(s.alert && trial.cross ? .orange:.primary)
                Spacer()
                if s.running {
                    Button("停止"){s.cancel()}.buttonStyle(Tile(stop:true))
                }else if trial.running{
                    Button{trial.end()}label:{Label("停止",systemImage:"stop.fill")}.buttonStyle(Tile(stop:true))
                } else {
                    Button("手动挑战"){failed="";trial.start(auto:false)}.buttonStyle(Tile())
                    Button{failed="";trial.start()}label:{Label("自动测试",systemImage:"play.fill")}.buttonStyle(Tile(primary:true))
                }
            }
            Text(trial.cross ? "从目标绘制到独立窗口收到点击。首击含采集启动和模型预热，后续点击复用画面流。" : "自动测试读取画板像素，无需权限。跨窗口实测使用系统录屏、中文识别和真实鼠标事件。").font(.system(size:12)).foregroundColor(dim)
        }
    }
    func height(_ i:Int)->CGFloat{
        guard i<trial.rows.count else{return 4}
        let maxMS=trial.rows.map{$0.delay}.max() ?? 1
        return max(4,30*trial.rows[i].delay/max(1,maxMS))
    }
    func save(){
        let p=NSSavePanel();p.nameFieldStringValue="Glide-\(Int(Date().timeIntervalSince1970)).csv"
        if p.runModal() == .OK, let u=p.url {do{try trial.export(u)}catch{failed=error.localizedDescription}}
    }
}

struct ConfigView:View {
    @ObservedObject var s:Session
    var selected:String{
        if s.ark{return "方舟"}
        if s.codex{return "Codex"}
        if s.url.contains("deepseek.com"){return "DeepSeek"}
        if s.url.contains("api.openai.com"){return "OpenAI"}
        if s.url.contains("127.0.0.1") || s.url.contains("localhost"){return "本地"}
        return "自定义"
    }
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text("权限与模型").font(.system(size:23,weight:.semibold))
                if Bundle.main.bundleIdentifier=="dev.glide.macos.local" {
                    Label("本机版",systemImage:"checkmark.seal").font(.callout).foregroundStyle(.secondary)
                        .help(Bundle.main.bundlePath)
                }
                Spacer()
                Button{s.refresh()}label:{Label("重新检查",systemImage:"arrow.clockwise")}.buttonStyle(Tile())
            }
            HStack(spacing:13){
                permission("辅助功能","自主浏览、键盘和鼠标事件","cursorarrow.click.2",s.assist,"Accessibility")
                permission("屏幕录制","识别目标窗口中的文字","macwindow",s.capture,"ScreenCapture")
            }
            VStack(alignment:.leading,spacing:15){
                HStack{
                    Text("模型设置").font(.system(size:15,weight:.semibold))
                    Spacer()
                    HStack(spacing:3){
                        ForEach(["方舟","Codex","DeepSeek","OpenAI","本地"],id:\.self){opt in
                            Button{choose(opt)}label:{
                                Text(opt).font(.system(size:13,weight:.medium)).padding(.horizontal,13).frame(height:28)
                                    .foregroundStyle(opt==selected ? Color.white:.primary)
                                    .background(opt==selected ? ocean:.clear,in:Capsule())
                            }.buttonStyle(.plain)
                        }
                    }.padding(3).background(Color.secondary.opacity(0.1),in:Capsule())
                }
                if s.ark {
                    VStack(alignment:.leading,spacing:9) {
                        HStack {
                            Text(Ark.label).font(.system(size:16,weight:.semibold))
                            Spacer()
                            Button(s.connection){s.preconnect()}.controlSize(.small).disabled(s.connection=="连接中…").help("仅建立 HTTPS 连接，不发送密钥或指令")
                            Text("火山方舟 · Coding").font(.system(size:12)).foregroundStyle(.secondary)
                        }
                        Text(Ark.model).font(.system(size:12,design:.monospaced)).foregroundStyle(.secondary)
                        HStack {
                            Text("API Key")
                            SecureField("输入方舟密钥，仅本次会话使用",text:$s.key).textFieldStyle(.roundedBorder)
                            if s.key.isEmpty && s.localArkFile != nil {
                                Button("从本机载入"){s.loadLocalArk()}.controlSize(.small)
                            }
                        }
                    }
                } else if s.codex {
                    HStack(spacing:14){
                        Image(systemName:"terminal").font(.system(size:22,weight:.medium)).foregroundStyle(s.dark ? .cyan:ocean).frame(width:46,height:46).background(ocean.opacity(0.10),in:RoundedRectangle(cornerRadius:13))
                        VStack(alignment:.leading,spacing:5){
                            Text("GPT-6.1 Terra").font(.system(size:17,weight:.semibold))
                            Text(Terra.executable == nil ? "未找到 Codex，请安装并登录。" : "使用 Codex 的登录状态，无需 API Key。").foregroundStyle(.secondary)
                        }
                        Spacer()
                    }.frame(height:82)
                }else{
                    Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:10){
                        GridRow{Text("接口地址");TextField("Chat Completions URL",text:$s.url)}
                        GridRow{Text("模型名称");TextField("模型 ID",text:$s.model)}
                        GridRow{Text("API Key");SecureField("仅保留在当前会话内",text:$s.key)}
                    }.textFieldStyle(.roundedBorder).controlSize(.regular)
                }
                Divider()
                HStack{
                    Label("规划时附上目标窗口截图",systemImage:"photo")
                    Spacer()
                    Toggle("附图",isOn:$s.includeFrame).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                Text(s.ark ? "纯视觉操作会发送指令、应用名、动作记录与目标窗口截图，包括窗口内的对话框。浏览功能会发送页面标题和候选链接摘要。请先检查敏感信息。":s.codex ? "规划时，Codex 会将指令、应用名和可选截图发给 OpenAI，并消耗当前账户额度。请先检查敏感信息。" : "规划时，指令、应用名和可选截图会发往上方地址，可能产生费用。请先检查地址和敏感信息。").font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.panel(20)
            VStack(alignment:.leading,spacing:7){
                if !s.assist || !s.capture {Label("如果权限尚未生效，请退出后重新打开应用。",systemImage:"arrow.clockwise")}
            }.font(.system(size:12)).foregroundStyle(.secondary).padding(.leading,4)
            Spacer(minLength:0)
        }
    }
    func choose(_ name:String){
        if selected==name {return}
        s.axMode=false;s.coordinateMode=false;s.key=""
        switch name{
        case "方舟":s.url=Ark.endpoint;s.model=Ark.model;s.includeFrame=false
        case "Codex":s.url=Terra.endpoint;s.model=Terra.model
        case "DeepSeek":s.url="https://api.deepseek.com/chat/completions";s.model="deepseek-flash"
        case "OpenAI":s.url="https://api.openai.com/v1/chat/completions";s.model="gpt-4.1-mini"
        default:s.url="http://127.0.0.1:11434/v1/chat/completions";s.model="qwen3-vl:2b"
        }
    }
    func permission(_ title:String,_ detail:String,_ symbol:String,_ ok:Bool,_ name:String)->some View{
        HStack(spacing:11){
            Image(systemName:symbol).font(.system(size:18,weight:.medium)).frame(width:32)
            VStack(alignment:.leading,spacing:5){Text(title).font(.headline);Text(detail).foregroundColor(dim).font(.system(size:12))}
            Spacer()
            if ok{Label("已允许",systemImage:"checkmark.circle.fill").foregroundStyle(s.dark ? Color.mint:Color(rgb:0x087b5e)).font(.system(size:12,weight:.medium))}
            else{Button("去授权"){s.settings(name)}.buttonStyle(Tile(primary:true))}
        }.frame(height:47).panel(14)
    }
}

extension Session {
    var asksForResult:Bool {desktop==nil && (try? WebPolicy(text.clean))?.resultGoal != nil}
    var webGoal:Bool {
        guard desktop==nil,supportsBrowsing,(try? WebPolicy(text.clean)) != nil else{return false}
        if let first=try? Step.parse(text.clean).first {
            if case .launch=first {return true}
            return false
        }
        return true
    }
    func startAgent(quick:Bool=false) {
        let goal=text.clean
        guard !busy,!goal.isEmpty,supportsBrowsing else{return}
        if chromeRoute {startChrome(quick:quick);return}
        if asksForResult && (!ark || quick) {status("请切换至方舟，使用并行浏览。",true);return}
        if ark && !quick && key.clean.isEmpty {
            if compact {Console(s:self).resize()}
            page=2;status("请在方舟设置里输入 API Key。",true);return
        }
        plannedSeconds=nil
        let useArk=ark,engine=provider,secret=key
        guard AXIsProcessTrusted() else{status("请在设置中为 Glide 开启辅助功能，再试自主浏览。",true);return}
        gen+=1
        let token=gen,start=timeNow()
        running=true
        marker?.orderOut(nil);marker=nil
        status(quick ? "准备快速浏览 · Esc 停止":engine+" 正在准备自主浏览 · Esc 停止")
        monitor=NSEvent.addGlobalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown]){[weak self] e in
            if e.type != .keyDown || e.keyCode==53 || useArk {
                Task {@MainActor in if self?.gen==token && self?.running==true {self?.cancel()}}
            }
        }
        operation=Task {
            defer {
                if gen==token {
                    if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    running=false;operation=nil
                }
            }
            do {
                let agent=try WebAgent(goal:goal,provider:engine){[weak self] message,read in
                    guard let self,self.gen==token else{return}
                    self.status(message)
                    if read || (!message.hasPrefix("正在查找") && !message.hasPrefix(engine)) {
                        self.log(Entry(title:message,detail:String(format:"+%.2f s",timeNow()-start)))
                    }
                }
                if !compact {Console(s:self).resize()}
                let url:String
                if quick {url=try await agent.runQuick()}
                else if useArk {url=try await Ark.browse(goal:goal,key:secret,agent:agent)}
                else {url=try await Terra.shared.plan(goal:goal,app:"Safari",jpeg:nil,agent:agent)}
                try Task.checkCancellation()
                guard gen==token else{return}
                let total=String(format:"%.2f s",timeNow()-start)
                let route=quick ? "本地规则":useArk ? "本地选链 \(agent.localChoices) 次 · DeepSeek \(agent.modelCalls+agent.hintCalls) 次":engine
                let result=agent.policy.resultGoal != nil ? "候选页，请核对":agent.semanticMatches>0 ? "语义匹配，请核对":"已验证"
                status(total+" · "+route+" · "+result+" · "+url)
                log(Entry(title:url,detail:total))
            } catch {
                if gen==token {
                    status(error.localizedDescription,true)
                    log(Entry(title:note,detail:"停止",bad:true))
                }
            }
        }
    }
}

extension Session {
    func startDesktop(directory:URL?=nil,home:URL=FileManager.default.homeDirectoryForCurrentUser) {
        guard !busy,let plan=desktop else{return}
        if plan.needsAX && !AXIsProcessTrusted() {status("请先在系统设置中允许辅助功能。",true);return}
        gen+=1
        let token=gen,start=timeNow()
        running=true;alert=false
        marker?.orderOut(nil);marker=nil
        let planning=plannedSeconds
        plannedSeconds=nil
        status("准备执行 · "+plan.route)
        monitor=NSEvent.addGlobalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown]){[weak self] e in
            Task { @MainActor in
                if self?.gen==token && self?.running==true {self?.cancel()}
            }
        }
        operation=Task {
            defer {
                if gen==token {
                    if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
                    running=false;operation=nil
                }
            }
            guard gen==token,!Task.isCancelled else{return}
            if !compact {Console(s:self).resize()}
            let report:(String,Bool)->Void={ [weak self] message,finished in
                guard let self,self.gen==token else{return}
                self.status(message)
                if finished {self.log(Entry(title:message,detail:String(format:"+%.2f s",timeNow()-start)))}
            }
            let task=DesktopAgent(folder:directory,home:home,report:report)
            do {
                let result=try await task.run(plan){goal in
                    // The local desktop shortcut never sends selected file names or output to a model.
                    let browser=try WebAgent(goal:goal,update:report)
                    return try await browser.runQuick()
                }
                try Task.checkCancellation()
                guard gen==token else{return}
                let duration=timeNow()-start
                let elapsed=String(format:"%.2f s",duration)
                status(elapsed+" · "+result)
                log(Entry(title:plan.route,detail:elapsed))
                if let planning {
                    log(Entry(title:String(format:"规划 %.2f s  +  执行 %.2f s  ·  不含审核",planning,duration),
                              detail:String(format:"%.2f s",planning+duration)))
                }
            } catch {
                if gen==token {
                    let message=error.localizedDescription
                    status(message,true)
                    log(Entry(title:message,detail:"停止",bad:true))
                }
            }
        }
    }
}

struct VisionScope:View {
    @ObservedObject var s:Session
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label(s.targetLabel,systemImage:"macwindow")
                    .font(.headline).lineLimit(1)
                if s.selected==0 && s.automatic != nil {Text(s.target==nil ? "开始时打开":"已自动识别").foregroundStyle(ocean).font(.caption)}
                Spacer()
                Menu {
                    Button("仅当前应用"){s.secondPID=0}
                    ForEach(s.apps.filter{$0.processIdentifier != s.target?.processIdentifier},id:\.processIdentifier){app in
                        Button(app.localizedName ?? "App"){s.secondPID=app.processIdentifier}
                    }
                }label:{
                    Text(s.apps.first{$0.processIdentifier==s.secondPID}?.localizedName ?? "添加第二个应用").lineLimit(1)
                }.fixedSize().disabled(s.target==nil || s.windowVision)
                Text("最多 20 步").font(.callout).foregroundStyle(.secondary)
            }
            Text(s.visionHint).lineLimit(2)
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            DirectExecutionNotice(s:s)
        }.padding(.horizontal,16).disabled(s.busy)
    }
}

private struct DirectExecutionNotice:View {
    @ObservedObject var s:Session
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            HStack(spacing:10) {
                Label("直接执行",systemImage:"bolt.fill").font(.callout).foregroundStyle(ocean)
                Spacer()
                Picker("指针",selection:$s.pointer) {
                    ForEach(DivePointer.allCases,id:\.self){p in Text(p.rawValue).tag(p)}
                }.labelsHidden().fixedSize()
                Picker("模型",selection:$s.diveModel) {
                    ForEach(DiveModel.allCases,id:\.self){m in Text(m.rawValue).tag(m)}
                }.labelsHidden().fixedSize().onChange(of:s.diveModel) {_,model in
                    if model == .astra && s.astraKey.isEmpty {s.showAstra=true}
                }
                if s.diveModel == .astra {
                    Button {s.showAstra.toggle()} label: {Image(systemName:"key")}
                    .popover(isPresented:$s.showAstra) {
                        VStack(alignment:.leading,spacing:10) {
                            Text("GPT-6.3 Astra · Portdan").font(.headline)
                            Text("仅本次会话使用。任务和所选窗口信息会发送到 portdan.com。").font(.caption)
                            SecureField("Portdan API Key",text:$s.astraKey)
                            Button("完成"){s.showAstra=false}
                        }.padding().frame(width:340)
                    }
                }
            }
            Text("点击和按键会直接生效，回车可能发送消息。按 Esc 或移动鼠标可停止后续动作。")
                .font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}
