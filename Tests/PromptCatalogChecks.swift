import Foundation

@main
struct PromptCatalogChecks {
    static func main() throws {
        let args = CommandLine.arguments
        let names = ["actions", "history", "research", "ink", "transfer-read", "transfer-write"]
        let initial = PromptCatalog.snapshot()
        if args[1] == "unbundled" {
            precondition(!initial.isComplete && initial.missingNames == names)
            return
        }
        let source = URL(fileURLWithPath: args[2], isDirectory: true)
        precondition(initial.isComplete && initial.missingNames.isEmpty, "Missing: \(initial.missingNames)")
        for name in names {
            let data = try Data(contentsOf: source.appendingPathComponent(name + ".md"))
            precondition(Data(initial.text(name).utf8) == data && initial.text(name + ".md") == initial.text(name))
        }
        let actions = initial.text("actions")
        // Both flags must be described as opt-in, regardless of prose vs. assignment notation.
        for flag in ["actionChunk.enabled", "actionChunk.finalSpace"] {
            let pattern = NSRegularExpression.escapedPattern(for: flag) + #"\s*(?:=|为)\s*true\b"#
            precondition(actions.range(of: pattern, options: .regularExpression) != nil, "Missing gate: \(flag)")
        }
        precondition(initial.text("ink").hasPrefix("\n") && !initial.text("ink").contains("输入操作仍严格每轮一条"))
        precondition(initial.revision.count == 64 && initial.revision == PromptCatalog.snapshot().revision)
        guard args[1] == "overrides" else { return }

        let dir = URL(fileURLWithPath: args[4], isDirectory: true)
        let file = dir.appendingPathComponent("actions.md")
        let fm = FileManager.default
        let replacement = "\n新规则\n第二行\n"
        try Data(replacement.utf8).write(to: file)
        let frozen = PromptCatalog.snapshot()
        precondition(frozen.isComplete && frozen.text("actions") == replacement)
        precondition(frozen.revision != initial.revision && initial.text("actions") == actions)
        for name in names.dropFirst() { precondition(frozen.text(name) == initial.text(name)) }
        try Data("\n新规则\n第三行\n".utf8).write(to: file)
        let next = PromptCatalog.snapshot()
        precondition(frozen.text("actions") == replacement && next.revision != frozen.revision)
        precondition(next.text("actions") == "\n新规则\n第三行\n")
        try Data(actions.utf8).write(to: file)
        precondition(PromptCatalog.snapshot().revision == initial.revision)

        for invalid in [Data(), Data(" \t\n".utf8), Data("\u{feff}\u{200b}".utf8), Data([0xff]),
                        Data([65, 0]), Data(repeating: 65, count: 32769)] {
            try invalid.write(to: file)
            precondition(PromptCatalog.snapshot().revision == initial.revision)
        }
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: source.appendingPathComponent("history.md"))
        precondition(PromptCatalog.snapshot().revision == initial.revision)
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        try Data(replacement.utf8).write(to: dir.appendingPathComponent("history.md"))
        let partial = PromptCatalog.snapshot()
        precondition(partial.text("actions") == actions && partial.text("history") == replacement)
    }
}
