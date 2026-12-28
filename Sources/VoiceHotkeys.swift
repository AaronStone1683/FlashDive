import AppKit
import Carbon
import SwiftUI

// Register only these three chords. The shortcut handler never reads other keys.
// Keep installation separate from registration so test/CLI builds stay inert.
@MainActor final class VoiceHotkeys: ObservableObject {
    static let shared = VoiceHotkeys()
    private static let preference = "glide.globalShortcuts"
    private static let signature: OSType = 0x474C5643 // GLVC
    enum Kind: UInt32, CaseIterable {
        case voice = 1, bar, draw
        var key: UInt32 { UInt32(self == .voice ? kVK_ANSI_V : self == .draw ? kVK_ANSI_D:kVK_ANSI_G) }
        var label: String { self == .voice ? "⌃⇧⌘V" : self == .draw ? "⌥D":"⌃⇧⌘G" }
    }
    @Published private(set) var enabled = false
    @Published private(set) var issue: String?
    private weak var session: Session?
    private var registered = [EventHotKeyRef]()
    private var handler: EventHandlerRef?
    private var held = Set<Kind>()

    func install(_ session: Session) {
        uninstall()
        self.session = session
        if UserDefaults.standard.bool(forKey: Self.preference) { register() }
    }

    func uninstall() {
        unregister()
        session = nil
        issue = nil
    }

    func setEnabled(_ value: Bool) {
        guard session != nil else { return }
        issue = nil
        if value { register() } else { unregister() }
        UserDefaults.standard.set(enabled, forKey: Self.preference)
    }

    private func register() {
        guard !enabled else { return }
        let target = GetApplicationEventTarget()
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(target, { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == VoiceHotkeys.signature,
                  let kind = Kind(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            // The application event target is dispatched by AppKit on the main thread.
            MainActor.assumeIsolated { VoiceHotkeys.shared.handle(kind, pressed: pressed) }
            return noErr
        }, events.count, &events, nil, &handler)
        guard status == noErr else {
            issue = "Unable to register global shortcuts."
            unregister()
            return
        }
        for kind in Kind.allCases {
            var key: EventHotKeyRef?
            let status = RegisterEventHotKey(kind.key, UInt32(kind == .draw ? optionKey:controlKey | shiftKey | cmdKey),
                EventHotKeyID(signature: Self.signature, id: kind.rawValue), target, 0, &key)
            guard status == noErr, let key else {
                issue = "\(kind.label) unavailable. Check keyboard shortcuts and try again."
                unregister()
                return
            }
            registered.append(key)
        }
        enabled = true
    }

    private func unregister() {
        enabled = false
        held.removeAll()
        for ref in registered { UnregisterEventHotKey(ref) }
        registered.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    private func handle(_ kind: Kind, pressed: Bool) {
        guard enabled else { return }
        guard pressed else { held.remove(kind); return }
        guard held.insert(kind).inserted, let s = session else { return }
        Self.perform(kind, session: s)
    }

    static func perform(_ kind: Kind, session s: Session) {
        guard s.simpleHome, let window = s.window else { return }
        let voice = s.liveSpeech
        if kind == .voice && voice.enabled { voice.stop(); return }
        guard s.areaPicker == nil, NSApp.modalWindow == nil, window.attachedSheet == nil else { return }
        if kind == .draw {s.toggleInk();return}
        if s.inkPad.drawing {s.inkPad.finish();return}
        let visible = window.isVisible && !window.isMiniaturized && !NSApp.isHidden
        if kind == .bar && visible {
            voice.stop()
            window.orderOut(nil)
            return
        }
        if !visible {
            NSApp.unhideWithoutActivation()
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.orderFrontRegardless()
        }
        if kind == .bar {
            guard !s.running else { return }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            if let field = (window as? DiveWindow)?.editor { window.makeFirstResponder(field) }
            return
        }
        guard !s.running, window.isVisible else { return }
        // Don't activate FlashDive here. Live Voice needs the existing foreground target.
        voice.start(s, language: UserDefaults.standard.string(forKey: "dictationLocale") ?? VoiceRecognition.defaultLanguage)
    }
}

struct VoiceShortcutSettings: View {
    @ObservedObject private var shortcuts = VoiceHotkeys.shared
    var body: some View {
        Toggle(isOn: Binding(get: { shortcuts.enabled }, set: { shortcuts.setEnabled($0) })) {
            Text("Global shortcuts")
            Text(shortcuts.issue ?? "⌃⇧⌘V Live Voice   ·   ⌃⇧⌘G Bar   ·   ⌥D Draw")
                .font(.caption).foregroundStyle(shortcuts.issue == nil ? Color.secondary : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
        }.toggleStyle(.switch)
    }
}
