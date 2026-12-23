// swift-tools-version: 5.9
import PackageDescription
import Foundation

// CLI checks share the production sources. No XCTest (full Xcode), GUI,
// network, code signing or model credentials are needed on a CLT-only Mac.
let core = ["ActionProtocol.swift", "ActionChunk.swift", "ChunkRefusal.swift", "DiveActionHistory.swift"]
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
func excluding(_ directory: String, except keep: [String]) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(directory).path)
        .filter { !keep.contains($0) && !$0.hasPrefix(".") }.map { directory + $0 }
}
let excluded = try excluding("", except:["Sources", "Tests"]) + excluding("Sources/", except:core) + excluding("Tests/", except:["Core"])
let package = Package(name: "GlideCore", platforms: [.macOS("15.0")], targets: [
    .executableTarget(name:"CoreChecks", path:".", exclude:excluded,
                      sources:core.map { "Sources/"+$0 } + ["Tests/Core"])
])
