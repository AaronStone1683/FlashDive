import Foundation

/// One newline-delimited MCP connection, one active user-approved request.
/// The protocol can only report state. No prompt, application name, API data,
/// screenshots, or arbitrary localized errors are ever copied into tool results.
@MainActor final class FlashDiveMCPProtocol {
    typealias Object = [String: Any]
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    enum State: String {
        case idle, awaitingApproval = "awaiting_approval", running
        case declined, finished, stopped, timedOut = "timed_out", needsSetup = "needs_setup", failed
        var active: Bool { self == .awaitingApproval || self == .running }
    }
    private enum Phase { case fresh, negotiated, ready }
    private var phase = Phase.fresh
    private var pendingID: NSObject?
    private var ticket: UUID?
    private var state = State.idle
    let write: (Data) -> Void
    var approve: ((UUID, String) -> Void)?
    var stop: (() -> Void)?

    init(write: @escaping (Data) -> Void) { self.write = write }

    private static func tool(_ name: String, _ description: String,
                             key: String? = nil, schema: Object = [:]) -> Object {
        let props: Object = key.map { [$0: schema] } ?? [:]
        return ["name": name, "description": description,
                "inputSchema": ["type": "object", "properties": props,
                                "required": Array(props.keys), "additionalProperties": false] as Object]
    }
    private static let tools = [
        tool("flashdive_run", "Request one desktop task on the Mac. Requires local approval. Waits for the run to end. Use only explicit user instructions, never secrets. No screen or text output.",
             key: "command", schema: ["type": "string", "minLength": 1, "maxLength": 300]),
        tool("flashdive_status", "Read this connection’s current or last task ID and state."),
        tool("flashdive_cancel", "Stop the active task identified by flashdive_status.",
             key: "taskId", schema: ["type": "string", "format": "uuid"])
    ]

    private func reply(_ id: NSObject, _ body: Object, fault: Bool = false) {
        let message: Object = ["jsonrpc": "2.0", "id": id, fault ? "error" : "result": body]
        if var data = try? JSONSerialization.data(withJSONObject: message) {
            data.append(10)
            write(data)
        }
    }
    private func error(_ code: Int, _ message: String, _ id: NSObject = NSNull()) {
        reply(id, ["code": code, "message": message], fault: true)
    }
    private func result(_ id: NSObject, failure: String? = nil) {
        var status: Object = ["state": state.rawValue]
        if let ticket { status["taskId"] = ticket.uuidString }
        if let failure { status["error"] = failure }
        guard let text = try? JSONSerialization.data(withJSONObject: status) else { return }
        reply(id, ["content": [["type": "text", "text": String(decoding: text, as: UTF8.self)]],
                   "isError": failure != nil])
    }
    private static func validID(_ id: Any?) -> NSObject? {
        if let id = id as? String, id.utf8.count <= 128 { return id as NSString }
        if let n = id as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
           Int64(n.stringValue) != nil { return n }
        return nil
    }
    private static func command(_ value: Any?) -> String? {
        guard let s = value as? String, (1...300).contains(s.unicodeScalars.count),
              !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              s.unicodeScalars.allSatisfy({ scalar in
                  switch scalar.properties.generalCategory {
                  case .control, .format, .lineSeparator, .paragraphSeparator: return false
                  default: return true
                  }
              }) else { return nil }
        return s
    }
    func receive(_ line: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed) else {
            error(-32700, "Parse error"); return
        }
        guard let request = json as? Object, request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String else {
            error(-32600, "Invalid Request"); return
        }
        let params = request["params"] as? Object ?? [:]
        guard let rawID = request["id"] else {
            if method == "notifications/initialized", phase == .negotiated { phase = .ready }
            if method == "notifications/cancelled",
               let id = Self.validID(params["requestId"]), pendingID == id {
                cancel(reply: false)
            }
            return
        }
        guard let id = Self.validID(rawID) else { error(-32600, "Invalid ID"); return }
        guard pendingID != id else { error(-32600, "Request ID already in use", id); return }
        guard request["params"] == nil || request["params"] is Object else {
            error(-32602, "Invalid params", id); return
        }
        switch method {
        case "initialize":
            guard phase == .fresh, let version = params["protocolVersion"] as? String,
                  params["capabilities"] is Object, params["clientInfo"] is Object else {
                error(-32602, "Invalid initialization", id); return
            }
            phase = .negotiated
            let serverVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
            reply(id, ["protocolVersion": Self.versions.contains(version) ? version : Self.versions[0],
                       "capabilities": ["tools": ["listChanged": false]],
                       "serverInfo": ["name": "flashdive", "version": serverVersion]])
        case "ping": reply(id, [:])
        case "tools/list", "tools/call":
            guard phase == .ready else { error(-32002, "Initialize first", id); return }
            if method == "tools/list" { reply(id, ["tools": Self.tools]); return }
            guard let name = params["name"] as? String,
                  params["arguments"] == nil || params["arguments"] is Object else {
                error(-32602, "Invalid tool call", id); return
            }
            let args = params["arguments"] as? Object ?? [:]
            // Also accept tool names cached by clients before the rename.
            let legacy = ["glide_run":"flashdive_run", "glide_status":"flashdive_status", "glide_cancel":"flashdive_cancel"]
            switch legacy[name] ?? name {
            case "flashdive_status" where args.isEmpty:
                result(id)
            case "flashdive_cancel" where args.count == 1 && args["taskId"] is String:
                guard state.active, let ticket,
                      ticket.uuidString == (args["taskId"] as? String)?.uppercased() else {
                    result(id, failure: "No matching active task"); return
                }
                cancel(reply: true)
                result(id)
            case "flashdive_run" where args.count == 1:
                guard let command = Self.command(args["command"]) else {
                    error(-32602, "Use a single plain-text instruction, 1–300 characters", id); return
                }
                guard !state.active else { result(id, failure: "Busy"); return }
                guard let approve else { result(id, failure: "Approval unavailable"); return }
                let key = UUID()
                pendingID = id; ticket = key; state = .awaitingApproval
                approve(key, command)
            default: error(-32602, "Invalid tool or arguments", id)
            }
        default: error(-32601, "Method not found", id)
        }
    }

    func begin(_ key: UUID) -> Bool {
        guard key == ticket, state == .awaitingApproval else { return false }
        state = .running
        return true
    }
    func finish(_ key: UUID, _ outcome: State, reply: Bool = true) {
        guard key == ticket, let id = pendingID, !outcome.active, outcome != .idle else { return }
        pendingID = nil; state = outcome
        stop?()
        if reply { result(id, failure: outcome == .finished ? nil : outcome.rawValue) }
    }
    func cancel(reply: Bool) {
        if let ticket { finish(ticket, .stopped, reply: reply) }
    }
}
