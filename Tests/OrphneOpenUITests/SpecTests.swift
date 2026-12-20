import Foundation
import OpenUI
import Testing
@testable import OrphneOpenUI

// The spec test passes, and fails when a component changes.

/// A model no shipped library has: adding it stands for "a component changed".
@OpenUIModel
struct TestOnlyExtra {
    var name: String
}

@Suite struct SpecTests {
    /// The committed `openui-spec.json` is what the library exports. Run with OPENUI_UPDATE_SPEC=1 to rewrite it
    /// after changing a component, then regenerate the prompt (README.md, "When a component changes").
    @Test func committedSpecMatchesTheLibrary() throws {
        try OpenUI.checkSpec(OrphneLibrary.library, at: PackagePaths.spec)
    }

    @Test func specCheckFailsWhenAComponentChanges() throws {
        // Against a copy, so a run with OPENUI_UPDATE_SPEC=1 cannot write the changed spec over the real one.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("orphne-openui-spec-\(UUID().uuidString).json")
        try FileManager.default.copyItem(at: PackagePaths.spec, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        let changed = try OrphneLibrary.library.validatedExtend(components: [TestOnlyExtra.self])
        #expect(changed.specJSON != OrphneLibrary.library.specJSON)
        let committed = try String(contentsOf: copy, encoding: .utf8)
        #expect(committed == OrphneLibrary.library.specJSON + "\n")
        #expect(committed != changed.specJSON + "\n")
        if ProcessInfo.processInfo.environment["OPENUI_UPDATE_SPEC"] == nil {
            #expect(throws: OpenUISpecChanged.self) { try OpenUI.checkSpec(changed, at: copy) }
        }
    }

    @Test func libraryHasTheSixteenComponents() {
        #expect(OrphneLibrary.library.componentNames == [
            "Patch", "Lane", "Ink", "Slices", "SliceGroup",
            "Stutter", "Repeat", "Copy", "Feel", "Ramp", "Accent", "Mute",
            "Fader", "Toggle", "Pin", "Panel",
        ])
        #expect(OrphneLibrary.parser.rootName == "Patch")
        // Arguments are positional, in declaration order.
        #expect(OrphneLibrary.library.component(named: "Stutter")?.props == ["marks", "says", "lane", "from", "to", "rate"])
        #expect(OrphneLibrary.library.component(named: "Patch")?.props == ["lanes", "inks", "slices", "reads", "controls"])
    }
}
