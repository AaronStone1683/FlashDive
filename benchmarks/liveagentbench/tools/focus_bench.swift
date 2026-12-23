import AppKit
import ApplicationServices
func attr(_ e:AXUIElement,_ k:String)->CFTypeRef?{var v:CFTypeRef?;AXUIElementCopyAttributeValue(e,k as CFString,&v);return v}
func text(_ e:AXUIElement,_ k:String)->String{attr(e,k) as? String ?? ""}
let args=CommandLine.arguments
let apps=NSRunningApplication.runningApplications(withBundleIdentifier:"com.microsoft.edgemac")
guard apps.count==1,AXIsProcessTrusted() else{exit(2)}
let app=apps[0],root=AXUIElementCreateApplication(app.processIdentifier)
AXUIElementSetMessagingTimeout(root,2)
let windows=attr(root,"AXWindows") as? [AXUIElement] ?? []
if args.count<2{print("windows",windows.count);exit(2)}
let needle=args[1]
var matches=windows.filter{text($0,"AXTitle").contains(needle)}
if matches.isEmpty {
    func tabs(_ e:AXUIElement,_ depth:Int=0)->[AXUIElement]{
        if depth>8 || text(e,"AXRole")=="AXWebArea" {return []}
        let role=text(e,"AXRole"),name=text(e,"AXTitle")+text(e,"AXDescription")+text(e,"AXHelp")
        if ["AXRadioButton","AXTab"].contains(role),name.contains(needle){return [e]}
        return ((attr(e,"AXChildren") as? [AXUIElement]) ?? []).flatMap{tabs($0,depth+1)}
    }
    let found=windows.flatMap{w in tabs(w).map{(w,$0)}}
    guard found.count==1 else {print("matchingTabs",found.count,"windowCount",windows.count);exit(3)}
    guard AXUIElementPerformAction(found[0].1,kAXPressAction as CFString) == .success else{print("tab press failed");exit(4)}
    matches=[found[0].0]
}
if matches.count != 1 {print("matchingWindows",matches.count,"windowCount",windows.count);exit(3)}
let w=matches[0]
if (attr(w,"AXMinimized") as? NSNumber)?.boolValue==true {_=AXUIElementSetAttributeValue(w,"AXMinimized" as CFString,kCFBooleanFalse)}
app.activate(options:[.activateAllWindows,.activateIgnoringOtherApps])
let result=AXUIElementPerformAction(w,kAXRaiseAction as CFString)
_=AXUIElementSetAttributeValue(w,kAXMainAttribute as CFString,kCFBooleanTrue)
_=AXUIElementSetAttributeValue(w,kAXFocusedAttribute as CFString,kCFBooleanTrue)
Thread.sleep(forTimeInterval:0.25)
func web(_ e:AXUIElement,_ depth:Int=0)->AXUIElement? {
    if depth>10{return nil}
    if text(e,"AXRole")=="AXWebArea" {return text(e,"AXURL").contains("127.0.0.1:31487/") ? e:nil}
    for c in (attr(e,"AXChildren") as? [AXUIElement]) ?? [] {if let v=web(c,depth+1){return v}}
    return nil
}
var focusResult:AXError = .noValue
if let page=web(w){focusResult=AXUIElementSetAttributeValue(page,kAXFocusedAttribute as CFString,kCFBooleanTrue)}
Thread.sleep(forTimeInterval:0.15)
print("raised",result.rawValue,"documentFocus",focusResult.rawValue,"frontIsEdge",NSWorkspace.shared.frontmostApplication?.bundleIdentifier=="com.microsoft.edgemac","titleMatches",text(w,"AXTitle").contains(needle))
exit(result == .success ? 0:4)
