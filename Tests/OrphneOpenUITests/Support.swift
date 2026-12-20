import Foundation
import OpenUILang
@testable import OrphneOpenUI

/// Where the package's files are, found from this test file.
enum PackagePaths {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // OrphneOpenUITests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // the package
    static let resources = root.appendingPathComponent("Sources/OrphneOpenUI/Resources")
    static let spec = resources.appendingPathComponent("openui-spec.json")
    static let prompt = resources.appendingPathComponent("system-prompt.txt")
    static let promptInputs = resources.appendingPathComponent("system-prompt.inputs.json")
    static let promptFolder = root.appendingPathComponent("Prompt")
    static let golden = root.appendingPathComponent("Tests/OrphneOpenUITests/Golden")
}

/// The canvas the fixtures are written against: the toy's two-bar hat and kick canvas.
let demoCanvas = Gate.Canvas(
    description: ToyInstrument.demoCanvas,
    targets: Dictionary(uniqueKeysWithValues: ToyInstrument.demoCanvas.lanes.map { ($0.name, ToyEngine.targets(family: $0.family)) }))

extension GateResult {
    /// The codes of the issues, for short assertions.
    var codes: [String] { issues.map(\.code) }
}

/// The demo canvas with a third lane: a drum break cut into eight slices.
let breakCanvas: Gate.Canvas = {
    var description = ToyInstrument.demoCanvas
    description.lanes.append(.init(name: "break", family: "break", sliceCuts: [1, 2, 3, 4, 5, 6, 7]))
    var targets = demoCanvas.targets
    targets["break"] = ToyEngine.targets(family: "break")
    return Gate.Canvas(description: description, targets: targets)
}()

/// A program on `breakCanvas`: program A plus the break lane.
let breakProgram = """
    root = Patch([hats, kick, brk], [indigo], [cuts], [], [])
    hats = Lane("hat", "free", 0)
    kick = Lane("kick", "free", 0)
    brk = Lane("break", "sixteenth", 1)
    indigo = Ink("indigo", "open", 0, 1)
    cuts = Slices(brk, [SliceGroup([0, 1], "tight", "choke"), SliceGroup([6, 7], "wash", "reverse")])
    """
