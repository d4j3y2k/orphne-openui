import Foundation
@testable import OrphneOpenUI

/// Three example programs that several tests share.
enum Programs {
    /// A: hats and kick in free time; indigo ink opens the hat.
    static let a = """
        root = Patch([hats, kick], [indigo], [], [], [])
        hats = Lane("hat", "free", 0)
        kick = Lane("kick", "free", 0)
        indigo = Ink("indigo", "open", 0, 1)
        """

    /// B: the same ink, re-read: kicks on an 8th grid, indigo is a filter, cyan is a delay send.
    static let b = """
        root = Patch([hats, kick], [indigo, cyan], [], [], [])
        hats = Lane("hat", "free", 0)
        kick = Lane("kick", "eighth", 1)
        indigo = Ink("indigo", "lpf", 0.15, 1)
        cyan = Ink("cyan", "delay", 0, 0.7)
        """

    /// C: B plus two controls: swing pinned over bar 2 of the hats, and a fader that pushes hits late.
    static let c = """
        $swing = 30
        $late = 0.5
        root = Patch([hats, kick], [indigo, cyan], [], [], [swingBar2, lazy])
        hats = Lane("hat", "free", 0)
        kick = Lane("kick", "eighth", 1)
        indigo = Ink("indigo", "lpf", 0.15, 1)
        cyan = Ink("cyan", "delay", 0, 0.7)
        swingBar2 = Pin(4, 8, Fader("Swing bar 2", "swing", $swing, hats))
        lazy = Fader("Quiet hits later", "late", $late)
        """

    /// The prompt's first example: program A with the kick on a grid and one reading, a roll on the last beat.
    static let roll = """
        root = Patch([hats, kick], [indigo], [], [r7], [])
        $roll = 3
        hats = Lane("hat", "free", 0)
        kick = Lane("kick", "eighth", 1)
        indigo = Ink("indigo", "open", 0, 1)
        r7 = Stutter(["m7"], "roll the last beat", hats, 7, 8, $roll)
        """

    /// Build: one fader drives three things on two lanes. A rising line across the hats and the kick (mark m4)
    /// became `$build`: it raises a high-pass filter on the hats over the line's span, rolls the last beat
    /// harder, ducks the kick by `1 - 0.8 * $build`, and past halfway rewires what indigo means.
    static let build = """
        root = Patch([hats, kick], [indigo], [], [r4, r7], [build])
        $build = 0
        hats = Lane("hat", "free", 0)
        kick = Lane("kick", "eighth", 1)
        indigo = Ink("indigo", $build > 0.5 ? "drive" : "open", 0, 1)
        build = Pin(6, 8, Fader("Build", "hpf", $build, hats))
        r4 = Ramp(["m4"], "duck the kick as it builds", kick, 6, 8, "level", 1, 1 - 0.8 * $build)
        r7 = Stutter(["m7"], "roll harder as it builds", hats, 7, 8, @Round(1 + 3 * $build))
        """
}

/// Compares a config with the JSON committed under Golden/. Run the tests with ORPHNE_UPDATE_GOLDEN=1 to
/// rewrite the files after a deliberate change, then read the diff.
enum Golden {
    static func json(_ config: FreehandConfig) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try encoder.encode(config), as: UTF8.self) + "\n"
    }

    /// The committed JSON for `name`, or nil when it was just rewritten.
    static func committed(_ name: String, rewriteWith config: FreehandConfig) throws -> String? {
        let url = PackagePaths.golden.appendingPathComponent("\(name).json")
        if ProcessInfo.processInfo.environment["ORPHNE_UPDATE_GOLDEN"] == "1" {
            try FileManager.default.createDirectory(at: PackagePaths.golden, withIntermediateDirectories: true)
            try json(config).write(to: url, atomically: true, encoding: .utf8)
            return nil
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}
