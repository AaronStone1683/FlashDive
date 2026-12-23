import Foundation
import CryptoKit

/// Take once before starting a task. No lookups touch disk after snapshot().
struct PromptCatalog: Sendable {
    private static let names = ["actions", "history", "research", "ink", "transfer-read", "transfer-write"]
    private static let maxBytes = 32 * 1024
    private let texts: [String: String]
    let revision: String

    var missingNames: [String] { Self.names.filter { texts[$0] == nil } }
    var isComplete: Bool { texts.count == Self.names.count }

    /// Check isComplete at task admission. Never silently omit a required policy.
    func text(_ name: String) -> String {
        let key = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        guard let text = texts[key] else { preconditionFailure("Missing or unknown prompt: \(name)") }
        return text
    }

    static func snapshot() -> PromptCatalog {
        var base: URL?
        // For a loose executable Foundation can report its directory as Resources.
        // Never trust an adjacent Prompts directory in a production CLI process.
        if Bundle.main.bundleURL.pathExtension == "app",
           let resources = Bundle.main.resourceURL, resources.lastPathComponent == "Resources" {
            base = resources.appendingPathComponent("Prompts", isDirectory: true)
        }
        var texts = load(base?.path)
        #if FLASHDIVE_LIVE_TEST
        // Offline runners include both loose binaries and fixture apps without resources.
        if texts.isEmpty {
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Prompts", isDirectory: true)
            texts = load(source.path)
        }
        #endif
        texts.merge(load(overridePath())) { _, override in override }

        // Fixed order and NUL separators: names and text boundaries are unambiguous.
        var bytes = Data()
        for name in names {
            bytes.append(contentsOf: name.utf8)
            bytes.append(0)
            bytes.append(contentsOf: (texts[name] ?? "").utf8)
            bytes.append(0)
        }
        let revision = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return PromptCatalog(texts: texts, revision: revision)
    }

    private static func overridePath() -> String? {
        var args = CommandLine.arguments.dropFirst().makeIterator()
        var path: String?
        while let arg = args.next(), arg != "--" {
            if arg == "--prompt-dir" {
                guard path == nil, let value = args.next(), value.hasPrefix("/") else { return nil }
                path = value
            } else if arg.hasPrefix("--prompt-dir=") {
                let value = String(arg.dropFirst("--prompt-dir=".count))
                guard path == nil, value.hasPrefix("/") else { return nil }
                path = value
            }
        }
        return path
    }

    private static func load(_ path: String?) -> [String: String] {
        guard let path else { return [:] }
        let directory = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return [:] }
        defer { close(directory) }
        var result = [String: String]()
        for name in names {
            result[name] = readText(directory, name + ".md")
        }
        return result
    }

    private static func readText(_ directory: Int32, _ file: String) -> String? {
        // Inspect the opened descriptor, not a separate path lookup. A FIFO must not block a task.
        let fd = openat(directory, file, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0, info.st_size <= maxBytes else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: maxBytes + 1), data.count == info.st_size,
              let text = String(data: data, encoding: .utf8),
              text.unicodeScalars.contains(where: { !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint }),
              !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control && $0 != "\t" && $0 != "\n" && $0 != "\r" })
        else { return nil }
        return text // Preserve intentional leading/trailing newlines, notably ink's initial LF.
    }
}
