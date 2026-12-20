# OrphneOpenUI

OrphneOpenUI is a Swift package that uses [OpenUI Lang](https://github.com/thesysdev/openui) to turn a handwritten word into live music controls for the notes you circle.

**[Watch the Sugar Plum demo](https://www.youtube.com/watch?v=KiMkWOUruQY)**

| Circle two kicks and write `delay` to echo just those hits. | Write `reverb` to give the circled hi-hats more room. |
| :--- | :--- |
| ![Two circled kicks beside a checked panel with delay handwritten above it and Delay at 60%](docs/images/delay-kicks.jpg) | ![Two circled hi-hat hits beside a checked panel with reverb handwritten above it, Room at 64% and Depth at 0%](docs/images/reverb.jpg) |

![The same handwritten delay beside its checked OpenUI Lang Panel statement with three Fader controls](docs/images/delay-code.png)

*The word becomes a `Panel` with three faders. Drag Delay to 60% and the live value reads `0.60`.*

The package checks each program against the instrument before applying it. The original hits stay where you drew them, and you can undo the change.

The OrphneUI iPad app and its audio engine are private. The example and tests run independently on a Mac with a silent toy instrument. They need no audio hardware, model or API key.

## What's in it

| Part | Main types | What it does |
| --- | --- | --- |
| Input | `SummonRequest`, `MarkedInstrument` | Describes the word the host read, where it was written and which instrument it belongs to. |
| Library | `OrphneLibrary` | Orphne's OpenUI components (`Patch`, `Lane`, `Ink`, `Fader`, `Toggle`, `Pin`, `Panel` and more), their spec, and the system prompts generated from it. |
| Writers | `W0Templates`, `OnDeviceWordWriter`, `ModelTransport`, `OpenAIResponsesTransport` | Who writes the program: templates on the device, Apple's on-device model for unknown words, or an optional cloud model. |
| Gate | `Gate` | Six checks every patch passes before the instrument sees it. A patch that fails changes nothing. |
| Compiler | `ProgramCompiler`, `FreehandConfig` | The program, compiled to plain values: lanes, inks, operations on hits, and controls. |
| Store and pipeline | `ProgramStore`, `MarkPipeline` | Checks a proposed change, keeps the live program and its history, and supports undo. |
| Code view | `CodeViewState`, `CodeViewCard` | The program as it streams in and is checked, line by line, for showing beside the canvas. |
| Instrument seam | `FreehandInstrumentAPI`, `MarkedInstrument`, `ToyInstrument` | The protocol an instrument implements, and a silent reference instrument (`ToyEngine` computes its hits). |

## Requirements

- Swift 6.4 or later. Tested with Swift 6.4.2 (Xcode 27.2) on macOS.
- macOS 14 or later to build and run the tests. The library also supports iOS 17 and later.
- Network access for the first build, which fetches OpenUI 1.3.0 and swift-syntax from GitHub.
- Optional: iOS 26 or macOS 26 with Apple Intelligence, for `OnDeviceWordWriter`.
- Optional: Node.js, to regenerate the prompts (see "When a component changes").

## Quick start

Run these commands from the package directory.

```sh
swift build
swift run DelayDemo
swift test
```

## From two circled kicks to a delay panel

[DelayDemo](Examples/DelayDemo/main.swift) starts where the iPad hands the package a word. In the screenshots, the app uses PencilKit to read the handwriting and remembers which hits you circled. The Mac demo supplies those inputs directly. It puts four kicks in a loop, selects the middle two and sets their delay to 60%.

```swift
import Foundation
import OrphneOpenUI

let kicks = (0..<4).map { ToyStroke(id: "k\($0)", lane: "kick", beat: Double($0), height: 0.8) }
let circled = Set(["k1", "k2"])
let kit = KickSelection(kicks: kicks, selected: circled)
let instrument = MarkedInstrument(kit)
let base = "root = Patch([kick], [], [], [], [])\nkick = Lane(\"kick\", \"free\", 0)"
let store = try ProgramStore(program: base, api: instrument, section: UUID())

var request = SummonRequest(id: "m1", word: "delay", span: BeatSpan(from: 1, to: 3), lane: "kick")
request.selectedHits = true
instrument.add(request.mark)
let pipeline = MarkPipeline(store: store, api: instrument, emit: { _ in })
await pipeline.summon(request)
print(store.program)

guard let delay = store.controls.first(where: { $0.label == "Delay" }) else { fatalError("No delay fader") }
store.setValue(.number(0.6), for: delay.variable)
print("Faders:", store.controls.map(\.label))
print("Delay by beat:", kit.hits().map { $0.values["delay"] ?? 0 })
```

### 1. Choose the hits

The circle picks out `k1` and `k2`. [KickSelection](Examples/DelayDemo/KickSelection.swift) is the demo's small instrument adapter. It sends those two hits through `ToyInstrument` and keeps the other two on the original program. The host keeps the selected IDs. The beat span on `SummonRequest` locates the writing.

### 2. Turn the word into OpenUI Lang

`instrument.add` registers the written mark as `m1`. For a known word like `delay`, `pipeline.summon` uses the local template and checks the resulting patch against the instrument. The new `Panel` refers back to `m1` and binds three faders to the kick lane.

### 3. Move the fader

The gate compiles the program into a `FreehandConfig`. The demo prints the program, moves the Delay fader with `store.setValue`, then prints the compiled control names and the delay send on each beat.

```text
root = Patch([kick], [], [], [], [p1])
kick = Lane("kick", "free", 0)
$delay1 = 0
$delayTime1 = 0.79
$delayFeedback1 = 0.5
p1 = Panel(["m1"], "delay", [Fader("Delay", "delay", $delay1, kick), Fader("Time", "delayTime", $delayTime1, kick), Fader("Dub", "delayFeedback", $delayFeedback1, kick)])
Faders: ["Delay", "Time", "Dub"]
Delay by beat: [0.0, 0.6, 0.6, 0.0]
```

`$delay1 = 0` is the starting value in the program. The live value changes to `0.6` without rewriting the text. Only the two circled kicks feed the delay. The toy computes those values silently.

## Who writes the program

Every patch goes through the same gate, whoever wrote it, so a writer can only propose. There are three writers.

**Templates (W0), on the device.** `SummonLexicon` maps known words to controls. `W0Templates.summon` writes the patch and `MarkPipeline` submits it through `ProgramStore`. A panel that passes the gate takes effect on the next beat. Both `delay` and `reverb` take this path without a model call.

**Apple's on-device model, for words.** A written word the package's table doesn't know ("dreamy") needs someone to decide what it means. When the cloud writer is off, unreachable or has no key, the host can assign `OnDeviceWordWriter.available()` to `pipeline.transport` before `beginSummon`. On iOS 26 or macOS 26 and later with Apple Intelligence available, Apple's local model picks up to four controls; Swift checks those choices against the offered targets and writes the OpenUI Lang itself. The same direction check and gate run before the panel goes live. The factory returns `nil` when the model is unavailable. Restore the usual transport before the next mark.

**A cloud model (W2), optional.** Supply a `ModelTransport` to stream a panel for an unknown word. `OpenAIResponsesTransport` calls OpenAI's Responses API and takes a closure that provides the key, so credentials stay in the host's secure storage. `RecordedTransport` replays saved replies for offline tests.

**Data leaving the device.** The default transport is `nil`. If you configure a cloud writer for an unfamiliar word, [SummonPrompt](Sources/OrphneOpenUI/Writers/SummonWriting.swift) describes the word, mark and lane, the panel to write, and the controls available there with their current values and ranges. The package sends no raw strokes.

## Written words

The mark pen lets you mark up the music as it plays. Circle hits to select them, write `reverb` beside them and move the Room fader. Scribble over the word to undo the effect. The iPad app reads the handwriting and keeps track of the selection. A different host can pass recognized settings to `WrittenSettings.read` and request effect panels through `SummonRequest`.

| Write | What the package reads |
| --- | --- |
| `tempo 114`, `114 bpm` | Set the tempo to 114 beats per minute. For a number written by the tempo display, the host calls `WrittenSettings.read("114", overTempo: true)`. |
| `free`, `grid free` | Turn off timing snap for new notes. Existing notes keep their timing. |
| `free scale`, `scale free` | Turn off pitch snap and keep the timing grid. |
| `roll`, `swing`, `accent` | Repeat hits, change the swing or raise the velocity of selected hits. |
| `lpf`, `hpf`, `filter` | `SummonLexicon` selects the low-pass filter, the high-pass filter or both, respectively. |
| `lpf 350`, `lpf 1.5k` | Set the low-pass cutoff to 350 Hz or 1,500 Hz. Bare whole numbers from 0 through 100 give a percentage of the fader's travel. Write `hpf 90 Hz` for a 90 Hz cutoff. |

**Chord names on the iPad.** The iPad app handles chord names and beat selections. With chords selected, write `Em/G` in empty space and draw two short chords. Circle the second and write `F#dim/A` beside it. The first keeps its original notes. You can also write a name directly across a chord.

- Start with A–G and an optional sharp or flat, as in `C#dim` or `Bb`.
- The supported qualities on F are `F`, `Fm`, `Fdim`, `Faug`, `Fsus2`, `Fsus4`, `F5`, `F7`, `Fmaj7`, `Fm7`, `Fadd9`, `F9`, `Fm9`, `F6`, `Fdim7` and `Fm7b5`.
- Put a chord tone after the slash to play it lowest. Try `C/E` or `Fm7/Ab`. You can also specify a voicing with `:low`, `:mid`, `:high` or `:spread`, as in `Cmaj7/G:spread`.

**Loop a passage on the iPad.** Circle the beat numbers 3 through 6 and write `loop`, `loop this` or `play this`. Only those four beats play. Write `loop all`, `loop off` or `all` to hear the whole block again. The notes and block length stay the same.

**A word with a number.** A number beside the word sets its main control in the same patch. For example, `reverb 55`, `reverb .55` and `reverb 55%` all set Room to 55%. Supply the number as a `SummonValue` on the request.

**A word the table doesn't know** ("dreamy") is written by a configured transport. `SummonPrompt` lists what a fader may drive there, the reply streams through the same events, and it is held to `Fader`s, `Toggle`s and one `Panel`. One fader may lead others (`0.2 + 0.6 * $dreamy`). It is asked with the small `OrphneLibrary.panelPrompt` and, if you set `MarkPipeline.wordEffort` from `WriterConfiguration.wordEffort`, with no thinking. While the reply arrives, `MarkPipeline.preview` holds each control that already passes the gate, for showing before the whole panel is applied.

**Up is always more of the word.** A fader may hold its variable through what it computes with it (`Fader("Murky", "lpf", 1 - 0.5 * $murky)`, `Gate.holds`), and `SummonDirection` turns round a fader a writer got backwards. A fader on a target that belongs to the whole canvas names no lane: `SummonLanes` takes off one a writer added. If there is no usable writer, `MarkPipeline.lastOffer` holds what to say and the nearest known word. `SummonRouter` can also pick targets alone.

**Offline words.** See "Apple's on-device model, for words" above. To time two synthetic word requests on a supported Mac, run `ORPHNE_MEASURE_LOCAL=1 swift test --filter OnDeviceWordWriterTests/measureAppleModel`.

## The gate and the instrument

Every writer goes through [Gate](Sources/OrphneOpenUI/Gate/Gate.swift). The first failing step stops the patch and reports why. The previous program keeps playing.

1. Extract whole statements and reject malformed or duplicate definitions.
2. Combine the incoming `Patch` root lists with the existing ones. Only `name = null` deletes an item.
3. Reject statements the root would leave unreachable.
4. Merge and parse with OpenUI Lang, checking references and syntax.
5. Compile with `ProgramCompiler` and check the `FreehandConfig` against the loop, mark bounds, lanes, slices, allowed targets and control limits. The checks exercise both switch positions and sample computed fader expressions at the limits and, where possible, an interior value.
6. Ask the instrument to validate the result before applying it.

To connect a different instrument, implement [FreehandInstrumentAPI](Sources/OrphneOpenUI/Seam/FreehandInstrumentAPI.swift) on the main actor. Use `describe` and `availableTargets` to expose what the canvas permits, `validate` and `preview` to check a configuration without changing playback, `apply` to schedule it and `setControl` for live adjustments. [ToyInstrument](Sources/OrphneOpenUI/Toy/ToyInstrument.swift) is the reference implementation.

## Watch the code change

`MarkPipeline` emits `PipelineEvent` values. To collect live view state, replace the two lines that create the pipeline and call `summon` in the example with this block.

```swift
var code = CodeViewState()
let pipeline = MarkPipeline(store: store, api: instrument) { event in
    code.apply(event)
}
await pipeline.summon(request)
if let event = code.evaluations(in: store.config) { code.apply(event) }
```

In SwiftUI, keep the state in the host and render `CodeViewCard(code)`. Rows show unfinished text (`▌`), a parsed statement (`·`), a passing patch (`✓`) or a rejection (`✗`) with reasons. The card shows which writer proposed each change and keeps superseded lines struck through. Forward `.controlMoved` events for fader changes and refresh `evaluations(in:)` after changes to show computed values beside their expressions. Undo restores the rows for the active program. `CodeViewState.replay(_:)` reconstructs the same view from saved events.

**One control, every line it drives.** When a fader is taken hold of, apply `code.follow(variable, in: store.program)` once, then `.controlMoved` and `evaluations(in:)` on each move. The card turns to the variable's declaration and every statement that reads it, with the text as written and the current value beside each line (`▸ 0.60`). For the delay fader, `ProgramStore.setValue` updates the bound value directly. `store.lastMove` reports how the change was applied.

**Offline.** Set `pipeline.isOffline` from the host's network monitor. The cloud writer is then not tried, and the card reads `offline · on-iPad reading` as soon as the on-device reading applies.

## Run the tests

```sh
swift test
```

After the first build, the tests run offline using recorded replies (`RecordedTransport`) and a silent instrument (`ToyInstrument`). They cover selection, templates, rejected patches, compiled configurations, streamed replies and the code view. `ExampleTests` checks the Swift listing above against the runnable demo.

Three tests are skipped unless you set them up:

- `promptRegeneratesByteIdentical` and `thePanelPromptRegeneratesByteIdentical` regenerate both prompts with Node and compare them byte for byte. Run `npm ci --ignore-scripts` in [Prompt](Prompt) first. Without Node, the hashes of the prompts' inputs are still checked.
- `measureAppleModel` times Apple's on-device model on two words: `ORPHNE_MEASURE_LOCAL=1 swift test --filter OnDeviceWordWriterTests/measureAppleModel`, on a Mac with Apple Intelligence.

## When a component changes

`OrphneLibrary` exposes the component library, parser and system prompt. The generated resources live in [Resources](Sources/OrphneOpenUI/Resources).

When changing a component, run `OPENUI_UPDATE_SPEC=1 swift test --filter SpecTests`, then `npm run generate` in `Prompt/` (after `npm ci --ignore-scripts`). If a compiled configuration intentionally changed, run `ORPHNE_UPDATE_GOLDEN=1 swift test --filter ProgramTests` from the package directory. Review the generated diffs and rerun `swift test`.

## License

OrphneOpenUI is available under the [MIT License](LICENSE). See [NOTICE](NOTICE) for the licenses of OpenUI, swift-syntax, `@openuidev/lang-core` and `zod`.
