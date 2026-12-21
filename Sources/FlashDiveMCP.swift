import AppKit
import Darwin

/// Only the --mcp process owns these file descriptors. Duplicating stdout
/// isolates MCP from incidental console prints in the regular app and its tools.
private final class MCPTransport: @unchecked Sendable {
    private let output: Int32
    private let writes = DispatchQueue(label: "dev.flashdive.mcp.output")
    private let slots = DispatchSemaphore(value: 64)

    init() {
        signal(SIGPIPE, SIG_IGN)
        output = dup(STDOUT_FILENO)
        guard output >= 0, fcntl(output, F_SETFD, FD_CLOEXEC) == 0,
              freopen("/dev/null", "w", stdout) != nil else { exit(1) }
    }
    func send(_ data: Data) {
        guard slots.wait(timeout: .now()) == .success else { exit(1) }
        writes.async { [self] in
            defer { slots.signal() }
            data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let n = Darwin.write(output, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { exit(1) }
                    offset += n
                }
            }
        }
    }
    func listen(_ server: FlashDiveMCP) {
        DispatchQueue(label: "dev.flashdive.mcp.input").async { [self] in
            var buffer = [UInt8](repeating: 0, count: 8192)
            var line = Data()
            var tooLarge = false
            while true {
                let size = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
                if size < 0 && errno == EINTR { continue }
                if size <= 0 { break }
                for byte in buffer.prefix(size) {
                    if byte == 10 {
                        let message = tooLarge ? Data() : line
                        DispatchQueue.main.sync { server.connection.receive(message) }
                        line = Data()
                        tooLarge = false
                    } else if line.count < 65_536 { line.append(byte) }
                    else { tooLarge = true }
                }
            }
            // Never execute an unterminated request on disconnect.
            DispatchQueue.main.sync { server.connection.cancel(reply: false) }
            writes.async { exit(0) }
        }
    }
}

@MainActor final class FlashDiveMCP: NSObject, NSApplicationDelegate {
    private let transport = MCPTransport()
    fileprivate lazy var connection = FlashDiveMCPProtocol(write: transport.send)
    private var panel: NSPanel?
    private var pending: (UUID, String)?
    private var status: NSStatusItem?
    private var timer: Task<Void, Never>?
    private var current: Session?
    private var keyMonitor: Any?

    static func run() -> Never {
        guard CommandLine.arguments.count == 2 else { exit(64) }
        let server = FlashDiveMCP()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = server
        withExtendedLifetime(server) { app.run() }
        exit(0)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        connection.approve = { [weak self] key, command in self?.present(key, command) }
        connection.stop = { [weak self] in self?.clear() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.connection.cancel(reply: true)
            return nil
        }
        transport.listen(self)
    }
    func applicationWillTerminate(_ notification: Notification) {
        connection.cancel(reply: false)
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }
    private func deadline(_ key: UUID, seconds: Int) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.connection.finish(key, .timedOut)
        }
    }
    private func present(_ key: UUID, _ command: String) {
        pending = (key, command)
        let window = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "FlashDive · MCP"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.hidesOnDeactivate = false
        let heading = NSTextField(labelWithString: "Allow this desktop task once?")
        heading.font = .boldSystemFont(ofSize: 17)
        let prompt = NSTextField(wrappingLabelWithString: command)
        prompt.font = .monospacedSystemFont(ofSize: 14, weight: .medium)
        prompt.lineBreakMode = .byCharWrapping
        let notice = NSTextField(wrappingLabelWithString:
            "An MCP client requested this task. Allowing it lets FlashDive control apps, type and click, and share the command and window images with DeepSeek via Ark. Press Esc to stop.")
        notice.textColor = .secondaryLabelColor
        let width: CGFloat = 408
        for field in [prompt, notice] {
            field.preferredMaxLayoutWidth = width
            field.maximumNumberOfLines = 0
            field.widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        let deny = NSButton(title: "Decline", target: self, action: #selector(decline(_:)))
        let allow = NSButton(title: "Allow once", target: self, action: #selector(accept(_:)))
        deny.keyEquivalent = "\r"
        for button in [deny, allow] { button.identifier = .init(key.uuidString) }
        let row = NSStackView(views: [deny, allow])
        let stack = NSStackView(views: [heading, prompt, notice, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 22, bottom: 20, right: 22)
        window.contentView = stack
        window.setContentSize(NSSize(width: width + 44, height: stack.fittingSize.height))
        window.center()
        panel = window
        deadline(key, seconds: 45)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    @objc private func decline(_ sender: NSButton) {
        guard let (key, _) = pending, sender.identifier?.rawValue == key.uuidString else { return }
        connection.finish(key, .declined)
    }
    @objc private func accept(_ sender: NSButton) {
        guard let (key, command) = pending, sender.identifier?.rawValue == key.uuidString,
              connection.begin(key) else { return }
        panel?.orderOut(nil)
        panel = nil; pending = nil
        deadline(key, seconds: 120)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "Stop FlashDive MCP"
        item.button?.target = self
        item.button?.action = #selector(cancelRun)
        status = item
        // One Session per approval. Do not inherit a conversational goal,
        // microphone, selections or cached results from a prior run.
        let session = Session()
        current = session
        session.simpleHome = true; session.axMode = true; session.appVision = true
        session.refresh()
        session.text = command
        if !session.launchOnly {
            guard session.assist, session.capture else {
                connection.finish(key, .needsSetup); return
            }
            session.restoreProviderKeys()
            if session.closeRequest == nil && session.activeArk.clean.isEmpty {
                connection.finish(key, .needsSetup); return
            }
        }
        Task { [weak self] in
            guard self?.current === session else { return }
            session.dispatchCommand(command)
            guard let work = session.operation else {
                self?.connection.finish(key, .failed); return
            }
            let token = session.gen
            await work.value
            guard self?.current === session else { return }
            self?.connection.finish(key, session.gen != token ? .stopped : session.alert ? .failed : .finished)
        }
    }
    @objc private func cancelRun() { connection.cancel(reply: true) }
    private func clear() {
        timer?.cancel(); timer = nil
        panel?.orderOut(nil); panel = nil; pending = nil
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = nil
        current?.cancel()
        current = nil
    }
}
