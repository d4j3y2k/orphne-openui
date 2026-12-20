import Foundation
import Testing

struct ExampleTests {
    @Test func readmeUsesTheRunnableExample() throws {
        let root = PackagePaths.root
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        let demo = try String(contentsOf: root.appendingPathComponent("Examples/DelayDemo/main.swift"), encoding: .utf8)
        #expect(readme.contains("```swift\n\(demo)```"))
    }
}
