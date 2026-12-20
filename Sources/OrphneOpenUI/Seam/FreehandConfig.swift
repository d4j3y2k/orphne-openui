// What a program compiles to: plain values the native instrument understands, with no OpenUI in them. The app
// keeps this beside the program as a cache, so bounce, export and older builds play a canvas without OpenUI.
//
// Every part keeps the `id` of the statement it came from, so an issue, a badge or a diff can point back at one
// line of the program.

/// A compiled patch for one canvas.
public struct FreehandConfig: Sendable, Equatable, Codable {
    /// The instrument lanes the program sets up: grid, snap, swing, key and scale.
    public var lanes: [Lane]
    /// What each effect ink colour drives.
    public var inks: [Ink]
    /// How the sliced lanes' slices are grouped.
    public var slices: [Slices]
    /// The readings, in program order. Each is one operation on the hits; drawn marks are never edited.
    public var ops: [FreehandOp]
    /// The faders and switches, with their values now.
    public var controls: [Control]
    /// The panels of controls a written word summoned. Their controls are in `controls` like any other; a panel
    /// only says which belong together and where they are drawn. An instrument can ignore this.
    public var panels: [Panel]

    /// A config from its parts. `ProgramCompiler` is what usually makes one.
    public init(lanes: [Lane] = [], inks: [Ink] = [], slices: [Slices] = [], ops: [FreehandOp] = [], controls: [Control] = [],
                panels: [Panel] = []) {
        self.lanes = lanes
        self.inks = inks
        self.slices = slices
        self.ops = ops
        self.controls = controls
        self.panels = panels
    }

    /// A config saved before panels existed has no `panels` key.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(lanes: values.decode([Lane].self, forKey: .lanes), inks: values.decode([Ink].self, forKey: .inks),
                      slices: values.decode([Slices].self, forKey: .slices), ops: values.decode([FreehandOp].self, forKey: .ops),
                      controls: values.decode([Control].self, forKey: .controls),
                      panels: values.decodeIfPresent([Panel].self, forKey: .panels) ?? [])
    }

    /// A summoned panel: the written word it came from and the controls it holds.
    public struct Panel: Sendable, Equatable, Codable {
        public var id: String
        /// The drawn word's mark. The panel is drawn where that mark is.
        public var marks: [String]
        /// The word as read.
        public var title: String
        /// The ids of its controls, in order.
        public var controls: [String]

        /// A panel `id` for the word read as `title`, holding `controls`.
        public init(id: String, marks: [String], title: String, controls: [String]) {
            self.id = id
            self.marks = marks
            self.title = title
            self.controls = controls
        }
    }

    /// One instrument lane: which lane of the canvas it is and how its hits are timed.
    public struct Lane: Sendable, Equatable, Codable {
        public var id: String
        /// The lane's name on the canvas (`CanvasDescription.Lane.name`).
        public var name: String
        /// The grid hits are pulled toward.
        public var grid: LaneGrid
        /// 0 plays hits as drawn, 1 puts them on the grid.
        public var snap: Double
        /// How far off-beats are delayed, in milliseconds (0-100).
        public var swingMs: Double
        /// TONAL: the key and the scale the lane's drawn notes play on while this config stands, on a lane with
        /// notes. nil leaves each as the lane has it. Omitted from a saved config when nil.
        public var key: TonalKey?
        /// TONAL: the scale, as for `key`.
        public var scale: TonalScale?

        /// A lane `name`, played as drawn unless a grid and a snap are given.
        public init(id: String, name: String, grid: LaneGrid = .free, snap: Double = 0, swingMs: Double = 0,
                    key: TonalKey? = nil, scale: TonalScale? = nil) {
            self.id = id
            self.name = name
            self.grid = grid
            self.snap = snap
            self.swingMs = swingMs
            self.key = key
            self.scale = scale
        }
    }

    /// What one effect ink colour's height drives, on every lane that accepts the target.
    public struct Ink: Sendable, Equatable, Codable {
        public var id: String
        /// The ink's colour.
        public var colour: InkColour
        /// What a mark's height in this colour sets.
        public var target: Target
        /// The value a mark at the bottom of a lane gives, 0-1.
        public var min: Double
        /// The value a mark at the top of a lane gives, 0-1.
        public var max: Double
        /// Between two marks: hold the last value (`step`) or glide to the next (`ramp`).
        public var hold: Hold

        /// An ink of `colour` that sets `target` from `min` to `max`.
        public init(id: String, colour: InkColour, target: Target, min: Double, max: Double, hold: Hold = .step) {
            self.id = id
            self.colour = colour
            self.target = target
            self.min = min
            self.max = max
            self.hold = hold
        }
    }

    /// How one lane's drawn slices are grouped.
    public struct Slices: Sendable, Equatable, Codable {
        public var id: String
        /// The lane's name.
        public var lane: String
        /// The groups, each with its slices, a sound and a mode.
        public var groups: [SliceGroup]

        /// The grouping of the lane `lane`'s slices.
        public init(id: String, lane: String, groups: [SliceGroup]) {
            self.id = id
            self.lane = lane
            self.groups = groups
        }
    }

    /// Slices that share a sound and a mode.
    public struct SliceGroup: Sendable, Equatable, Codable {
        /// Slice indices, from 0 in time order.
        public var slices: [Int]
        /// The sound the group plays, by name, when the program gives one.
        public var sound: String?
        /// Whether the slices play, play reversed, choke or are muted.
        public var mode: SliceMode

        /// A group of `slices`.
        public init(slices: [Int], sound: String? = nil, mode: SliceMode = .play) {
            self.slices = slices
            self.sound = sound
            self.mode = mode
        }
    }

    /// A fader or a switch, with the value it has now.
    public struct Control: Sendable, Equatable, Codable {
        /// A fader or a switch.
        public enum Kind: Sendable, Equatable, Codable {
            /// A fader on `target`, for one lane, by name, or (nil) every lane.
            case fader(target: ControlTarget, lane: String?)
            /// A switch. It drives nothing by itself: other statements read its variable.
            case toggle
        }

        /// The control's statement name, or `p3.1` for the first control written inside the panel `p3`.
        /// `FreehandInstrumentAPI.setControl` takes it.
        public var id: String
        /// The name shown on the control.
        public var label: String
        /// A fader, and what it moves, or a switch.
        public var kind: Kind
        /// A fader's position, or 0 / 1 for a switch.
        public var value: Double
        /// The beats a pinned control covers; nil for a control in the rack.
        public var span: BeatSpan?
        /// The `$variable` the control moves.
        public var variable: String?
        /// The panel it sits in, if a word summoned it.
        public var panel: String?

        /// The statement to point at for a problem with this control: its own, or its panel's when it is written
        /// inside one.
        public var statement: String { panel.map { id.hasPrefix($0 + ".") ? $0 : id } ?? id }

        /// A control `id`, shown as `label`, at `value`.
        public init(id: String, label: String, kind: Kind, value: Double, span: BeatSpan? = nil, variable: String? = nil, panel: String? = nil) {
            self.id = id
            self.label = label
            self.kind = kind
            self.value = value
            self.span = span
            self.variable = variable
            self.panel = panel
        }
    }
}

/// One reading, compiled: an operation on the hits of one lane over a span.
public struct FreehandOp: Sendable, Hashable, Codable {
    /// What a reading does to the hits in its span.
    public enum Action: Sendable, Hashable, Codable {
        /// Each hit plays `rate` times, a 32nd apart.
        case stutter(rate: Int)
        /// The cell repeats until `until` (nil: loop end, span.to: this part only). `steps` are hit offsets from the cell start; nil
        /// repeats the hits already drawn in the cell.
        case repeatCell(steps: [Double]?, until: Double?)
        /// The span's hits also play from `at`, on `toLane` (a lane's name) if given. A move silences the source.
        case copy(at: Double, mode: CopyMode, toLane: String?)
        /// Loosens the timing (`swing`, `drunk`) or, on a held line, adds `vibrato`; `amount` is 0-1.
        case feel(kind: FeelKind, amount: Double)
        /// Moves `target` from `start` to `end` across the span.
        case ramp(target: RampTarget, start: Double, end: Double)
        /// Plays the hits harder: `amount` 1 takes them to full velocity.
        case accent(amount: Double)
        /// Silences the hits.
        case mute
    }

    /// The reading's statement name.
    public var id: String
    /// The ids of the drawn marks it was read from.
    public var marks: [String]
    /// The reading in a few words, as its badge shows it.
    public var says: String
    /// The lane's name.
    public var lane: String
    /// The beats it acts on.
    public var span: BeatSpan
    /// What it does.
    public var action: Action
    /// The `$variable` bound to the reading's amount, if it has one (it then shows a small fader).
    public var variable: String?

    /// A reading `id`, read from `marks`, acting on `lane` over `span`.
    public init(id: String, marks: [String], says: String, lane: String, span: BeatSpan, action: Action, variable: String? = nil) {
        self.id = id
        self.marks = marks
        self.says = says
        self.lane = lane
        self.span = span
        self.action = action
        self.variable = variable
    }
}
