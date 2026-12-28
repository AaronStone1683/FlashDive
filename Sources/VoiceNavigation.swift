import AppKit
import Carbon

/// Only accept a complete, literal phrase. Navigation is never inferred from
/// a substring of a search, quotation, correction, or message.
enum VoiceNavigation:Equatable {
    enum Distance {case small,normal,page}
    case scroll(down:Bool,distance:Distance)
    case browserBack

    static func parse(_ text:String)->Self? {
        guard (2...48).contains(text.count) else{return nil}
        let phrase=text.clean.lowercased()
            .trimmingCharacters(in:CharacterSet(charactersIn:"。！!.")).clean
            .replacingOccurrences(of:#"^(?:请帮我|请|帮我|麻烦你|please\b)\s*"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
        if ["返回上一页","回到上一页","浏览器后退","go back one page","browser back"].contains(phrase) {
            return .browserBack
        }
        let chinese=phrase.replacingOccurrences(of:" ",with:"")
        if chinese.range(of:#"^(?:(?:往|向)?[上下](?:滚动?|滑动?)(?:一下|一点儿?)?|(?:往|向)[上下]翻(?:一下|一点儿?|一页)?)$"#,options:.regularExpression) != nil {
            return .scroll(down:chinese.contains("下") && !chinese.contains("上"),
                           distance:chinese.hasSuffix("一页") ? .page:(chinese.contains("一点") ? .small:.normal))
        }
        if phrase.range(of:#"^scroll (?:up|down)(?: a bit| a little| one page)?$"#,options:.regularExpression) != nil {
            return .scroll(down:phrase.hasPrefix("scroll down"),
                           distance:phrase.hasSuffix("page") ? .page:(phrase.contains(" a ") ? .small:.normal))
        }
        return nil
    }

    func scrollPixels(height:CGFloat)->Int? {
        guard case let .scroll(down,distance)=self else{return nil}
        let size=distance == .small ? 90:(distance == .normal ? 270:min(900,Int(height*0.70)))
        return down ? -size:size
    }
}

/// A navigation phrase never authorizes application activation. Pin the
/// surface on the first transcript. Validate it again at the final endpoint.
/// Only process-local identity and geometry survive between callbacks.
struct VoiceNavigationPin:Equatable {
    let generation:Int
    let selected:pid_t
    let surface:DiveSurface
    let browser:Bool
    func permits(_ action:VoiceNavigation,current:Self?) -> Bool {
        guard let current,current==self,current.surface.titleStamp==surface.titleStamp else{return false}
        return action != .browserBack || browser
    }

    @MainActor static func capture(_ s:Session)->Self? {
        guard !s.running,s.simpleHome,s.appVision,s.axMode,s.secondPID==0,s.areaPicker==nil,
              s.areaSelection==nil,!s.inkPad.drawing,!s.inkPad.isStroking,s.homeDraft.clean.isEmpty,
              (s.window as? DiveWindow)?.editor?.hasMarkedText() != true,
              CGPreflightPostEventAccess(),CGPreflightScreenCaptureAccess(),
              let app=NSWorkspace.shared.frontmostApplication,app.activationPolicy == .regular,
              app.processIdentifier != getpid(),let bundle=app.bundleIdentifier,!TaskMemory.protectedApp(bundle),
              s.selected==0 || s.selected==app.processIdentifier,
              (try? DiveWindows.foreground(app)) != nil,
              let front=DiveSurface.visible(app,panels:true).first,
              front.layer==0,front.rect.width>=240,front.rect.height>=180 else{return nil}
        if let prior=s.followUpApp {
            guard prior.processIdentifier==front.pid,let previous=s.conversation.surface,
                  previous.id==front.id,previous.titleStamp==front.titleStamp else{return nil}
        }
        return Self(generation:s.gen,selected:s.selected,surface:front,browser:s.browser(app))
    }

    @MainActor func dispatch(_ action:VoiceNavigation,in s:Session)->Bool {
        let center=CGPoint(x:surface.rect.midX,y:surface.rect.midY)
        guard permits(action,current:Self.capture(s)),!Task.isCancelled,
              (try? surface.verify(center)) != nil,
              NSEvent.pressedMouseButtons==0,
              NSEvent.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty else{return false}
        // No await, activation, extra gesture or fallback after dispatch.
        if let pixels=action.scrollPixels(height:surface.rect.height) {
            Driver.scroll(pixels,at:center,to:s.pointer == .virtual ? surface.pid:nil)
        }else{
            DiveInput.send(UInt16(kVK_ANSI_LeftBracket),.maskCommand,to:surface.pid)
        }
        return true
    }
}
