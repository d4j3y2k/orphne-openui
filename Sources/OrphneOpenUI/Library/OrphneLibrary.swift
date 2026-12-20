import Foundation
import OpenUI
import OpenUILang

/// Orphne's OpenUI component library: the sixteen components a patch program may use.
public enum OrphneLibrary {
    /// The name of the root component.
    public static let rootName = "Patch"

    /// The library, for `OpenUIView(...).openUILibrary(OrphneLibrary.library)`.
    public static let library = OpenUILibrary(
        root: Patch.self,
        components: [
            Patch.self,
            Lane.self, Ink.self, Slices.self, SliceGroup.self,
            Stutter.self, Repeat.self, Copy.self, Feel.self, Ramp.self, Accent.self, Mute.self,
            Fader.self, ToggleControl.self, Pin.self, Panel.self,
        ],
        componentGroups: [
            OpenUIGroup("Structure", [Patch.self, Lane.self, Ink.self, Slices.self, SliceGroup.self]),
            OpenUIGroup("Readings", [Stutter.self, Repeat.self, Copy.self, Feel.self, Ramp.self, Accent.self, Mute.self],
                        notes: ["- Every reading starts with the same five arguments: marks, says, lane, from, to."]),
            OpenUIGroup("Controls", [Fader.self, ToggleControl.self, Pin.self, Panel.self]),
        ]
    )

    /// The headless parser for the same library: what the gate and the compiler use. Built from the spec, so
    /// it accepts exactly what the prompt describes.
    public static let parser: OpenUILang.Library = {
        do {
            return try OpenUILang.Library(json: LangText(library.specJSON))
        } catch {
            preconditionFailure("OrphneLibrary: the library spec could not be compiled: \(error)")
        }
    }()
}

extension OrphneLibrary {
    /// The system prompt for a model that writes patches: lang-core's prompt for this library, in edit mode,
    /// with Orphne's preamble, rules and examples. Generated at build time by `Prompt/generate-prompt.mjs` from
    /// `openui-spec.json` and committed; the tests fail when it is stale.
    public static let systemPrompt: String = {
        guard let url = Bundle.module.url(forResource: "system-prompt", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("OrphneLibrary: system-prompt.txt is missing from the package's resources")
        }
        return text
    }()

    /// The system prompt for a written word's panel: the same generator over only the components a panel is
    /// made of (`Patch`, `Fader`, `Toggle`, `Panel`), with the panel's own rules and two examples. Under half the
    /// size of `systemPrompt`, and still long enough for a provider's prompt cache to keep it.
    public static let panelPrompt: String = {
        guard let url = Bundle.module.url(forResource: "panel-prompt", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("OrphneLibrary: panel-prompt.txt is missing from the package's resources")
        }
        return text
    }()
}
