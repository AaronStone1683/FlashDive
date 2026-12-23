import Foundation

/// One complete planner reply. Structural checks are pure and shared by replay
/// and production. A plan is never permission to dispatch to a desktop target.
struct ActionChunk {
    static let limit = 6
    enum Kind: String { case single, arrows, adjustment }
    let actions: [DiveAction]
    let kind: Kind

    struct Options {
        let enabled: Bool
        let finalSpace: Bool
        var payload: [String: Any] {
            ["enabled":enabled, "maxActions":enabled ? ActionChunk.limit:1, "finalSpace":enabled && finalSpace]
        }
    }

    // A bare Space may activate a default button. Require explicit user intent
    // as well as a stable canvas/web-area focus (checked again by ChunkTarget).
    static func permitsSpace(_ goal:String)->Bool {
        let positive=#"空格|\bspace(?:bar)?\b"#
        let negative=#"(?:不|别|禁止|无需|避免|勿)[^，。；\n]{0,16}空格|\b(?:not|never|avoid|without|don't|don’t)\b[^.\n]{0,40}\bspace(?:bar)?\b"#
        return goal.range(of:positive,options:[.regularExpression,.caseInsensitive]) != nil &&
            goal.range(of:negative,options:[.regularExpression,.caseInsensitive]) == nil
    }

    init(_ actions: [DiveAction], options: Options) throws {
        let invalid = Problem("动作协议：仅连续方向键（允许时末尾一次空格）或重复同一微调按钮，最多六步。其他操作单独一轮。")
        guard let first=actions.first, actions.count <= Self.limit else {throw invalid}
        self.actions=actions
        if actions.count == 1 {kind = .single; return}
        guard options.enabled else {throw Problem("动作协议：当前模式只允许一步。")}
        if first.verb == .click, first.args.count <= 2, actions.allSatisfy({$0 == first}) {
            kind = .adjustment
            return
        }
        for (index,action) in actions.enumerated() {
            guard action.verb == .press, let key=action.args.first else {throw invalid}
            if ["left","right","up","down"].contains(key) {continue}
            guard key == "space", options.finalSpace, index == actions.count-1 else {throw invalid}
        }
        kind = .arrows
    }

    /// Never retry a prefix. The caller commits each step synchronously, and
    /// returns false on a changed target, a rejected step or an early finish.
    @MainActor func execute(interval: Duration = .milliseconds(45),
                            step: (Int,DiveAction) async throws -> Bool) async throws {
        for (index,action) in actions.enumerated() {
            if index > 0 {try await Task.sleep(for:interval)}
            try Task.checkCancellation()
            guard try await step(index,action) else {return}
        }
    }
}
