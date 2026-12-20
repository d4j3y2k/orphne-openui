import CryptoKit
import Foundation
import Testing
@testable import OrphneOpenUI

// The prompt regenerates byte-identical.
//
// Two halves. The hashes always run: the committed prompt records the SHA-256 of everything it was built from,
// so changing a component (and so the spec), the options or the generator without regenerating fails here on any
// machine. The regeneration runs Node and compares bytes; it needs `npm install` in Prompt/ and is skipped
// where that has not been done, so a fresh checkout's package tests still pass.

@Suite struct PromptTests {
    static let langCore = PackagePaths.promptFolder.appendingPathComponent("node_modules/@openuidev/lang-core/package.json")

    static let node: URL? = {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let folders = path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"]
        return folders.map { URL(fileURLWithPath: $0).appendingPathComponent("node") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }()

    static var canRegenerate: Bool { node != nil && FileManager.default.fileExists(atPath: langCore.path) }

    static func sha256(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    @Test func committedPromptWasBuiltFromTheCurrentInputs() throws {
        let inputs = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: PackagePaths.promptInputs))
        let stale = "regenerate it: `npm run generate` in Prompt/"
        #expect(inputs["spec"] == (try Self.sha256(PackagePaths.spec)), "openui-spec.json changed since the prompt was generated; \(stale)")
        #expect(inputs["options"] == (try Self.sha256(PackagePaths.promptFolder.appendingPathComponent("prompt-options.json"))),
                "prompt-options.json changed since the prompt was generated; \(stale)")
        #expect(inputs["generator"] == (try Self.sha256(PackagePaths.promptFolder.appendingPathComponent("generate-prompt.mjs"))),
                "generate-prompt.mjs changed since the prompt was generated; \(stale)")
        #expect(inputs["langCore"] == "1.3.0")
    }

    @Test(.enabled(if: PromptTests.canRegenerate, "needs Node and `npm install` in Prompt/"))
    func promptRegeneratesByteIdentical() throws {
        let node = try #require(Self.node)
        let process = Process()
        process.executableURL = node
        process.arguments = ["generate-prompt.mjs", "--stdout"]
        process.currentDirectoryURL = PackagePaths.promptFolder
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let generated = out.fileHandleForReading.readDataToEndOfFile()
        let complaints = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(String(decoding: complaints, as: UTF8.self))")
        #expect(generated == (try Data(contentsOf: PackagePaths.prompt)))
    }

    @Test(.enabled(if: PromptTests.canRegenerate, "needs Node and `npm install` in Prompt/"))
    func thePanelPromptRegeneratesByteIdentical() throws {
        let node = try #require(Self.node)
        let process = Process()
        process.executableURL = node
        process.arguments = ["generate-prompt.mjs", "--stdout-panel"]
        process.currentDirectoryURL = PackagePaths.promptFolder
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let generated = out.fileHandleForReading.readDataToEndOfFile()
        let complaints = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(String(decoding: complaints, as: UTF8.self))")
        #expect(generated == (try Data(contentsOf: PackagePaths.resources.appendingPathComponent("panel-prompt.txt"))))
        #expect(String(decoding: generated, as: UTF8.self) == OrphneLibrary.panelPrompt)
    }

    @Test func thePackageServesTheCommittedPrompt() throws {
        let prompt = OrphneLibrary.systemPrompt
        #expect(prompt == (try String(contentsOf: PackagePaths.prompt, encoding: .utf8)))
        // Every component's signature is in it, and so are the rules that are ours.
        for name in OrphneLibrary.library.componentNames { #expect(prompt.contains("\n\(name)(")) }
        #expect(prompt.contains("root = Patch("))
        #expect(prompt.contains("`name = null`"))
        #expect(prompt.contains("Never infer a musical action from a shape"))
        // No tools, so no Query or Mutation sections.
        #expect(!prompt.contains("Query("))
        #expect(!prompt.contains("Mutation("))
    }
}
