// Compile only: swiftc -module-cache-path tmp/swift-module-cache adapters/glide_control.swift -o tools/glide_control
// AX-only control of the fixed Glide Home UI. Never synthesize input or address a task-app AX tree.
import AppKit
import ApplicationServices
import Security
import Dispatch

// BEGIN OFFLINE_TIMING_MODEL
// Pure receipt bookkeeping; tests exercise this in a Foundation/Dispatch-only harness.
// Runtime callers pass clocks captured at AX success/readback, never request or receipt end time.
struct ActionJournal {
    let requestStartedMonotonicNs:UInt64
    private(set) var performed=[String]()
    private(set) var actionTimings=[[String:Any]]()
    private(set) var commandReadbacks=[[String:Any]]()

    mutating func recordSet(at time:UInt64) {
        performed.append("set:Command")
        actionTimings.append(["action":"set:Command","monotonicNs":time,"phase":"ax_set_succeeded"])
    }
    mutating func recordPress(_ name:String,at time:UInt64) {
        let action="press:"+name
        performed.append(action)
        actionTimings.append(["action":action,"monotonicNs":time,"phase":"ax_press_succeeded"])
    }
    mutating func recordCommandReadback(at time:UInt64,phase:String) {
        commandReadbacks.append(["monotonicNs":time,"phase":phase])
        // This second phase belongs to a real preceding set, not to an identical pre-existing draft.
        if phase=="draft_after_set",performed.last=="set:Command" {
            actionTimings.append(["action":"set:Command","monotonicNs":time,"phase":"readback_verified"])
        }
    }
    func fields(finishedAt time:UInt64)->[String:Any] {
        ["timingSchema":"glide-control.ax-timings.v1","timingClock":"DispatchTime.uptimeNanoseconds",
         "requestStartedMonotonicNs":requestStartedMonotonicNs,"requestFinishedMonotonicNs":time,
         "actionsPerformed":performed,"actionTimings":actionTimings,"commandReadbacks":commandReadbacks,
         "modelAccepted":NSNull()]
    }
}
// END OFFLINE_TIMING_MODEL

// Capture before option parsing, goal I/O, process discovery, signature checks or AX work.
var journal=ActionJournal(requestStartedMonotonicNs:DispatchTime.now().uptimeNanoseconds)
let glideBundle = "dev.glide.macos.local"
var expectedLaunchID:String?
func signatureRequirement()throws->String {
    guard let pin=ProcessInfo.processInfo.environment["LIVEAGENTBENCH_CERT_SHA1"],
          pin.utf8.count==40,pin.allSatisfy({$0.isHexDigit}) else{try fail("certificate_pin_required")}
    return "identifier \"dev.glide.macos.local\" and certificate leaf = H\"\(pin)\""
}
let defaultAppURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Glide.app").resolvingSymlinksInPath()
let taskRoot = URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
struct Failure:Error { let code:String; init(_ code:String){self.code=code} }
var requestedOperation = "unknown"
var lastSnapshot: [String:Any]?
func emit(_ object:[String:Any]) {
    var receipt=object
    for (key,value) in journal.fields(finishedAt:DispatchTime.now().uptimeNanoseconds) {receipt[key]=value}
    if let data=try? JSONSerialization.data(withJSONObject:receipt,options:[.sortedKeys]),let text=String(data:data,encoding:.utf8) {print(text)}
}
func fail(_ code:String)throws -> Never {throw Failure(code)}
func canonical(_ url:URL?)->String? {url?.standardizedFileURL.resolvingSymlinksInPath().path}

struct Options {
    var command="state", pid:pid_t?, goalFile:String?, targetBundle:String?, appPath:String?, launchID:String?, overwrite=false
    init()throws {
        let args=Array(CommandLine.arguments.dropFirst())
        guard let first=args.first else{return}
        command=first=="--help" ? "help":first
        guard ["help","locate","state","draft","submit","replace","stop","continue","activity","quit-owned"].contains(command) else{try fail("invalid_command")}
        var seen=Set<String>(),i=1
        while i<args.count {
            let flag=args[i];i+=1
            guard seen.insert(flag).inserted else{try fail("duplicate_option")}
            if flag=="--overwrite-draft" {overwrite=true;continue}
            guard i<args.count else{try fail("missing_option_value")}
            let value=args[i];i+=1
            switch flag {
            case "--pid":guard let n=Int32(value),n>1 else{try fail("invalid_pid")};pid=n
            case "--launch-id":
                guard UUID(uuidString:value) != nil else{try fail("invalid_launch_id")}
                launchID=value
            case "--goal-file":goalFile=value
            case "--target-bundle":targetBundle=value
            case "--app-path":
                guard value.hasSuffix(".app"),!value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{try fail("invalid_app_path")}
                appPath=value
            default:try fail("invalid_option")
            }
        }
        if command=="quit-owned" && (pid==nil || launchID==nil) {try fail("ownership_required")}
        if ["draft","submit","replace"].contains(command) && goalFile==nil {try fail("goal_file_required")}
        if !["draft","submit","replace"].contains(command) && goalFile != nil {try fail("unexpected_goal_file")}
        if command != "locate" && targetBundle != nil {try fail("unexpected_target_bundle")}
        if overwrite && !["draft","replace"].contains(command) {try fail("unexpected_overwrite")}
    }
}
func readGoal(_ path:String)throws->String {
    let handle:FileHandle
    if path=="-" {handle = .standardInput}
    else {
        let url=URL(fileURLWithPath:path,relativeTo:taskRoot.appendingPathComponent("",isDirectory:true)).standardizedFileURL
        guard let opened=try? FileHandle(forReadingFrom:url) else{try fail("goal_unreadable")}
        handle=opened
    }
    defer{if path != "-" {try? handle.close()}}
    // A byte cap also bounds pathological combining-character input.
    var data=Data()
    while data.count<=65536 {
        guard let piece=try handle.read(upToCount:min(4096,65537-data.count)),!piece.isEmpty else{break}
        data.append(piece)
    }
    guard data.count<=65536,var goal=String(data:data,encoding:.utf8) else{try fail("goal_invalid_utf8_or_too_large")}
    if goal.utf8.last==10 {
        // CRLF is ONE extended grapheme cluster; hasSuffix("\n") does not match it.
        // Remove bytes so exactly one terminal LF/CRLF is accepted without changing the goal.
        goal=String(decoding:goal.utf8.dropLast(goal.hasSuffix("\r\n") ? 2:1),as:UTF8.self)
    }
    guard !goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{try fail("goal_empty")}
    guard goal.count<=1000 else{try fail("goal_over_1000_characters")}
    guard !goal.unicodeScalars.contains(where:{[Unicode.GeneralCategory.control,.lineSeparator,.paragraphSeparator].contains($0.properties.generalCategory)}) else{try fail("goal_must_be_one_line")}
    return goal
}
func resolveAppURL(_ raw:String?)throws->URL {
    guard let raw else{return defaultAppURL}
    let url=URL(fileURLWithPath:raw,relativeTo:taskRoot.appendingPathComponent("",isDirectory:true)).standardizedFileURL.resolvingSymlinksInPath()
    let allowedRoot=taskRoot.appendingPathComponent("tmp",isDirectory:true).path
    guard url.path==defaultAppURL.path || url.path.hasPrefix(allowedRoot+"/") else{try fail("app_path_outside_allowed_scope")}
    return url
}
// Bind every runner operation to the launch receipt, not just to a reusable PID.
// KERN_PROCARGS2: argc, executable path + padding, then NUL-separated argv.
func verifyLaunch(_ pid:pid_t,_ launchID:String)throws {
    var mib=[CTL_KERN,KERN_PROCARGS2,pid]
    var size=Int(sysconf(_SC_ARG_MAX))
    guard size>0 else{try fail("launch_identity_unavailable")}
    var bytes=[UInt8](repeating:0,count:size)
    guard sysctl(&mib,3,&bytes,&size,nil,0)==0,size>4 else{try fail("launch_identity_unavailable")}
    let argc=Int(bytes.withUnsafeBytes{$0.loadUnaligned(as:Int32.self)})
    guard argc>=3,let first=bytes[4..<size].firstIndex(of:0),
          let argv=bytes[first..<size].firstIndex(where:{$0 != 0}) else{try fail("launch_identity_unavailable")}
    let args=bytes[argv..<size].split(separator:0,maxSplits:argc,omittingEmptySubsequences:false)
    guard args.count>=argc,args[argc-2].elementsEqual("-liveAgentBenchLaunchID".utf8),
          args[argc-1].elementsEqual(launchID.utf8) else{try fail("launch_identity_mismatch")}
}
func validApp(_ pid:pid_t,appURL:URL=defaultAppURL)throws->NSRunningApplication {
    let identity=try signatureRequirement()
    let info=NSDictionary(contentsOf:appURL.appendingPathComponent("Contents/Info.plist"))
    let execName=(info?["CFBundleExecutable"] as? String) ?? "Glide"
    guard ["Glide","FlashDive"].contains(execName),
          let app=NSRunningApplication(processIdentifier:pid),!app.isTerminated,
          app.bundleIdentifier==glideBundle,canonical(app.bundleURL)==appURL.path,
          canonical(app.executableURL)==appURL.appendingPathComponent("Contents/MacOS/"+execName).path else{try fail("wrong_glide_process")}
    var requirement:SecRequirement?,code:SecCode?
    guard SecRequirementCreateWithString(identity as CFString,[],&requirement)==errSecSuccess,
          SecCodeCopyGuestWithAttributes(nil,[kSecGuestAttributePid as String:NSNumber(value:pid)] as CFDictionary,[],&code)==errSecSuccess,
          let code,let requirement,SecCodeCheckValidity(code,[],requirement)==errSecSuccess else{try fail("signature_mismatch")}
    if let id=expectedLaunchID {try verifyLaunch(pid,id)}
    return app
}
func locate(_ options:Options)throws->[String:Any] {
    let expectedURL=try resolveAppURL(options.appPath)
    // Process metadata only; never construct an AX element for a target application.
    let apps=NSWorkspace.shared.runningApplications.filter{!$0.isTerminated}
    let glides=apps.filter{$0.bundleIdentifier==glideBundle}
    var result:[String:Any]=["ok":true,"command":"locate","glidePids":glides.map{Int($0.processIdentifier)},"appPath":expectedURL.path]
    if glides.count==1 { _=try validApp(glides[0].processIdentifier,appURL:expectedURL);result["pid"]=Int(glides[0].processIdentifier) }
    if let target=options.targetBundle {
        guard target != glideBundle,target.range(of:#"^[A-Za-z0-9][A-Za-z0-9.-]+$"#,options:.regularExpression) != nil else{try fail("invalid_target_bundle")}
        let matches=apps.filter{$0.bundleIdentifier==target}
        result["targetBundle"]=target
        result["targetPids"]=matches.map{Int($0.processIdentifier)}
    }
    return result
}

func attr(_ e:AXUIElement,_ key:String)->CFTypeRef? {
    var value:CFTypeRef?
    return AXUIElementCopyAttributeValue(e,key as CFString,&value) == .success ? value:nil
}
func text(_ e:AXUIElement,_ key:String)->String {attr(e,key) as? String ?? ""}
func owned(_ e:AXUIElement,_ pid:pid_t)->Bool {var owner:pid_t=0;return AXUIElementGetPid(e,&owner) == .success && owner==pid}
func label(_ e:AXUIElement)->String {
    ["AXDescription","AXTitle","AXLabel"].map{text(e,$0)}.first{!$0.isEmpty} ?? ""
}
struct Node {
    let element:AXUIElement, parent:Int?, role:String, label:String, value:String, enabled:Bool?
    // Timestamp the successful AXValue response itself, not the end of a potentially long tree walk.
    let valueReadMonotonicNs:UInt64?
}
struct Snapshot {
    let pid:pid_t
    var nodes=[Node](), incomplete=false
    init(_ pid:pid_t) {
        self.pid=pid
        let root=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,0.15)
        guard let windows=attr(root,"AXWindows") as? [AXUIElement],!windows.isEmpty else{incomplete=true;return}
        let deadline=ProcessInfo.processInfo.systemUptime+3
        func walk(_ e:AXUIElement,_ parent:Int?,_ depth:Int) {
            guard !incomplete else{return}
            guard depth<=24,nodes.count<2000,ProcessInfo.processInfo.systemUptime<deadline else{incomplete=true;return}
            guard owned(e,pid) else{return}
            if nodes.contains(where:{CFEqual($0.element,e)}) {return}
            let role=text(e,"AXRole"),subrole=text(e,"AXSubrole")
            // Do not read secure values or descend into their children.
            if subrole=="AXSecureTextField" || role=="AXSecureTextField" {return}
            guard !role.isEmpty else{incomplete=true;return}
            let name=label(e)
            let isCommand=["AXTextArea","AXTextField"].contains(role) && name=="Command"
            let readValue=(role=="AXStaticText" || isCommand) ? attr(e,"AXValue") as? String:nil
            let valueReadAt=isCommand && readValue != nil ? DispatchTime.now().uptimeNanoseconds:nil
            let index=nodes.count
            nodes.append(Node(element:e,parent:parent,role:role,label:name,value:readValue ?? "",enabled:(attr(e,"AXEnabled") as? NSNumber)?.boolValue,valueReadMonotonicNs:valueReadAt))
            if let children=attr(e,"AXChildren") as? [AXUIElement] {for child in children {walk(child,index,depth+1)}}
        }
        for window in windows {walk(window,nil,0)}
    }
    var commands:[Node] {nodes.filter{["AXTextArea","AXTextField"].contains($0.role) && $0.label=="Command"}}
    func buttons(_ title:String)->[Node] {nodes.filter{$0.role=="AXButton" && $0.label==title}}
    func has(_ title:String)->Bool {!buttons(title).isEmpty}
    var popover:Bool {nodes.contains{$0.role=="AXPopover" || $0.role=="AXSheet" || $0.role=="AXDialog"}}
    var liveVoice:Bool {has("Stop Live Voice")}
    var running:Bool? {
        guard !incomplete,commands.count==1,!liveVoice else{return nil}
        if has("Stop") {return true}
        if has("Run") || has("Start Live Voice") {return false}
        return nil
    }
    var state:String {
        if incomplete {return "unknown"}
        if liveVoice {return "live_voice_running_unknown"}
        if running==true {return has("继续") ? "budget_paused":"running"}
        return running==false ? "idle":"unknown"
    }
    var staticTexts:[String] {nodes.filter{$0.role=="AXStaticText"}.map{$0.value.isEmpty ? $0.label:$0.value}.filter{!$0.isEmpty}}
    var json:[String:Any] {
        let texts=staticTexts
        var answer:Any=NSNull(),sources=[String](),answerStatus="not_exposed"
        // A conservative text-order candidate; raw evidence always accompanies it.
        let heads=texts.indices.filter{texts[$0]=="回答"}
        if heads.count==1,let start=heads.first,
           let end=texts.indices.first(where:{$0>start && (texts[$0]=="没有可核对的页面链接。" || texts[$0]=="来源 · 本次观察过的页面（去除查询参数）")}),end>start+1 {
            answer=texts[(start+1)..<end].filter{$0 != "复制回答和来源"}.joined(separator:"\n")
            answerStatus="ax_text_order_candidate"
            // Source rows end before history. Do not guess which later non-URL text is a citation.
            for line in texts.dropFirst(end+1) {
                if line.contains("https://") || line.contains("http://") {sources.append(line)} else{break}
            }
        }else if !heads.isEmpty {answerStatus="unknown_layout"}
        let activityVisible=texts.contains("Activity")
        return ["pid":Int(pid),"state":state,"running":running.map{$0 as Any} ?? NSNull(),
                "sampleComplete":!incomplete,"liveVoice":liveVoice,"popover":popover,
                "activityVisible":activityVisible,"command":commands.count==1 ? commands[0].value as Any:NSNull(),
                "buttons":nodes.filter{$0.role=="AXButton"}.map{["label":$0.label,"enabled":$0.enabled.map{$0 as Any} ?? NSNull()]},
                "statusTexts":texts,"answer":answer,"answerStatus":answerStatus,"sources":sources,
                "answerCompleteVerified":false,"observedAt":ISO8601DateFormatter().string(from:Date())]
    }
}

final class Control {
    let pid:pid_t, appURL:URL
    init(_ pid:pid_t,appURL:URL=defaultAppURL)throws {
        self.pid=pid;self.appURL=appURL;_=try validApp(pid,appURL:appURL)
        // Never request trust / open permissions. A runner must already have AX access.
        guard AXIsProcessTrusted() else{try fail("accessibility_not_granted")}
    }
    func snapshot()throws->Snapshot {
        _=try validApp(pid,appURL:appURL)
        let sample=Snapshot(pid);lastSnapshot=sample.json
        return sample
    }
    func ready(_ sample:Snapshot,allowPopover:Bool=false)throws {
        guard !sample.incomplete,sample.commands.count==1 else{try fail("home_ui_unknown_or_ambiguous")}
        guard !sample.liveVoice else{try fail("live_voice_not_supported")}
        guard allowPopover || !sample.popover else{try fail("close_popover_manually")}
    }
    func press(_ name:String,_ sample:Snapshot)throws {
        // This allowlist is intentionally not configurable by argv.
        guard ["Run","Stop","继续","Activity"].contains(name) else{try fail("button_not_allowed")}
        guard !sample.incomplete else{try fail("incomplete_ax_sample")}
        let matches=sample.buttons(name)
        guard matches.count==1,matches[0].enabled==true else{try fail("button_missing_disabled_or_ambiguous")}
        _=try validApp(pid,appURL:appURL)
        guard owned(matches[0].element,pid) else{try fail("foreign_ax_element")}
        guard label(matches[0].element)==name,text(matches[0].element,"AXRole")=="AXButton",
              (attr(matches[0].element,"AXEnabled") as? NSNumber)?.boolValue==true else{try fail("button_changed_before_press")}
        let result=AXUIElementPerformAction(matches[0].element,kAXPressAction as CFString)
        let returnedAt=DispatchTime.now().uptimeNanoseconds
        guard result == .success else{try fail("ax_press_failed")}
        // AX success only; no claim about the handler, model acceptance, or task outcome.
        journal.recordPress(name,at:returnedAt)
    }
    func wait(_ predicate:(Snapshot)->Bool)throws->Snapshot {
        let deadline=ProcessInfo.processInfo.systemUptime+4
        repeat {
            let sample=try snapshot()
            if !sample.incomplete && predicate(sample) {return sample}
            Thread.sleep(forTimeInterval:0.1)
        }while ProcessInfo.processInfo.systemUptime<deadline
        try fail("ui_transition_timeout")
    }
    func draft(_ goal:String,overwrite:Bool)throws->Snapshot {
        let sample=try snapshot();try ready(sample)
        guard sample.running != nil else{try fail("running_unknown")}
        let field=sample.commands[0]
        guard field.enabled != false,overwrite || field.value.isEmpty || field.value==goal else{try fail("different_draft_present")}
        let didSet=field.value != goal
        if didSet {
            var settable:DarwinBoolean=false
            guard AXUIElementIsAttributeSettable(field.element,kAXValueAttribute as CFString,&settable) == .success,settable.boolValue else{try fail("command_not_settable")}
            _=try validApp(pid,appURL:appURL)
            guard owned(field.element,pid) else{try fail("foreign_ax_element")}
            let result=AXUIElementSetAttributeValue(field.element,kAXValueAttribute as CFString,goal as CFString)
            let returnedAt=DispatchTime.now().uptimeNanoseconds
            guard result == .success else{try fail("ax_set_failed")}
            journal.recordSet(at:returnedAt)
        }
        let verified=try wait{$0.commands.count==1 && $0.commands[0].value==goal && $0.commands[0].valueReadMonotonicNs != nil}
        try recordReadback(verified,goal:goal,phase:didSet ? "draft_after_set":"draft_existing")
        return verified
    }
    func recordReadback(_ sample:Snapshot,goal:String,phase:String)throws {
        guard !sample.incomplete,sample.commands.count==1,sample.commands[0].value==goal,
              let readAt=sample.commands[0].valueReadMonotonicNs else{try fail("command_readback_unverified")}
        journal.recordCommandReadback(at:readAt,phase:phase)
    }
    func submit(_ goal:String)throws->Snapshot {
        let sample=try snapshot();try ready(sample)
        guard sample.running==false,sample.commands[0].value==goal else{try fail("not_idle_or_draft_mismatch")}
        try recordReadback(sample,goal:goal,phase:"submit_preflight")
        try press("Run",sample)
        Thread.sleep(forTimeInterval:0.2)
        // An immediate completion/preflight rejection is possible: do not claim success from a press.
        return try snapshot()
    }
    func execute(_ options:Options,goal:String?)throws->[String:Any] {
        var sample=try snapshot()
        switch options.command {
        case "state":break
        case "draft":sample=try draft(goal!,overwrite:options.overwrite)
        case "submit":sample=try submit(goal!)
        case "replace":
            try ready(sample)
            guard sample.running==true else{try fail("replace_requires_running")}
            sample=try draft(goal!,overwrite:options.overwrite)
            try ready(sample)
            if sample.running==true {
                try press("Stop",sample)
                sample=try wait{$0.running==false}
            }else if sample.running != false {try fail("running_unknown")}
            // Never AXConfirm or synthesize Return: busy Home only exposes Stop.
            sample=try submit(goal!)
        case "stop":
            try ready(sample,allowPopover:true)
            if sample.running==true {try press("Stop",sample);sample=try wait{$0.running==false}}
            else if sample.running != false {try fail("running_unknown")}
        case "continue":
            try ready(sample)
            guard sample.state=="budget_paused" else{try fail("not_budget_paused")}
            try press("继续",sample)
            sample=try wait{!$0.has("继续")}
        case "quit-owned":
            guard expectedLaunchID != nil,sample.running==false else{try fail("owned_idle_required")}
            let app=try validApp(pid,appURL:appURL)
            guard app.terminate() else{try fail("quit_request_failed")}
            // NSRunningApplication.isTerminated may stay cached while this CLI blocks
            // its main run loop. Signal 0 is a non-mutating process existence probe.
            for _ in 0..<50 {
                if Darwin.kill(pid,0) == -1 && errno == ESRCH {
                    return ["ok":true,"operation":"quit-owned","pid":Int(pid),"verifiedBy":"pid_absent"]
                }
                Thread.sleep(forTimeInterval:0.1)
            }
            try fail("quit_unverified")
        case "activity":
            try ready(sample,allowPopover:true)
            guard sample.running==false else{try fail("activity_requires_idle")}
            if !sample.staticTexts.contains("Activity") {
                guard !sample.popover else{try fail("close_popover_manually")}
                try press("Activity",sample)
                sample=try wait{$0.staticTexts.contains("Activity")}
            }
        default:try fail("invalid_command")
        }
        var output=sample.json
        output["ok"]=true;output["operation"]=options.command
        // emit() adds the same timing journal to success AND failure receipts.
        output["taskSuccess"]=NSNull()
        let outcomes=["state":"observed_only","draft":"draft_readback_verified","submit":"run_button_pressed",
                      "replace":"replacement_run_button_pressed","stop":"stopped_or_already_idle",
                      "continue":"budget_continue_button_pressed","activity":"activity_visible"]
        output["outcome"]=outcomes[options.command] ?? "unknown"
        if options.command=="replace" {output["semantics"]="non_atomic_stop_then_run_replacement_not_queue"}
        return output
    }
}

do {
    let options=try Options()
    requestedOperation=options.command
    expectedLaunchID=options.launchID
    if options.command != "help" {_=try signatureRequirement()}
    if options.command=="help" {
        emit(["ok":true,"usage":"glide_control --help | <locate|state|draft|submit|replace|stop|continue|activity> [--pid PID] [--goal-file PATH|-] [--overwrite-draft]; locate [--target-bundle ID]",
              "goalPaths":"Relative to benchmark task root; at most 1000 Characters; one line",
              "replaceSemantics":"Set draft, press Stop if still running, press Run; never queue or keyboard input",
              "timingSemantics":"actionTimings records AX success/readback only. press:Run + ax_press_succeeded is submission evidence, NOT model acceptance."])
    }else if options.command=="locate" {emit(try locate(options))}
    else {
        let expectedURL=try resolveAppURL(options.appPath)
        let goal=try options.goalFile.map{try readGoal($0)}
        let pid:pid_t
        if let supplied=options.pid {pid=supplied}
        else {
            let matches=NSRunningApplication.runningApplications(withBundleIdentifier:glideBundle).filter{!$0.isTerminated}
            guard matches.count==1 else{try fail("glide_missing_or_ambiguous")}
            pid=matches[0].processIdentifier
        }
        let control=try Control(pid,appURL:expectedURL)
        emit(try control.execute(options,goal:goal))
    }
}catch {
    var result:[String:Any]=["ok":false,"operation":requestedOperation,"outcome":"operation_failed",
                             "error":(error as? Failure)?.code ?? "control_failed","taskSuccess":NSNull()]
    if let lastSnapshot {result["lastObservation"]=lastSnapshot}
    if requestedOperation=="replace" {result["semantics"]="non_atomic_stop_then_run_replacement_not_queue"}
    emit(result)
    exit(1)
}
