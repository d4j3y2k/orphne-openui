// What one drawn mark asks for. Nobody types a request: this is the whole of it.

/// One drawn mark, as a request to the writers: the mark as the canvas holds it (its id, kind, span and lanes)
/// and what the recognizer measured of its shape.
///
/// Codable so an app can keep a mark's measurement with its song: "read as…" then works on a mark drawn before
/// the app was last closed. Every stored property is a key, so a new one needs a default when it is decoded.
public struct MarkRequest: Sendable, Equatable, Codable {
    /// The mark as the canvas holds it: id, kind, span and lanes.
    public var mark: CanvasDescription.DrawnMark
    /// The shape's own measurements: a zigzag's turns, a line's end heights, a wave's amplitude.
    public var geometry: MarkGeometry
    /// How sure the recognizer is, 0-1.
    public var confidence: Double
    /// Other kinds the recognizer considered, for "read as…".
    public var alternatives: [MarkAlternative]
    /// Only an explicit word can ask for a new reading. The other fields are also
    /// decoded from older songs so their existing programs still play.
    public var isWrittenRoll: Bool { word?.lowercased() == "roll" }
    public var word: String?
    /// On a canvas the instruments share: which of them the mark acts on, and why (`aimed`). Nil on a canvas of
    /// stacked lanes, where the mark's own lanes say it.
    public var aim: MarkAim?
    /// A box selected the source, or the beat containing a bare arrow's tail did.
    public var source: BeatSpan?
    /// W0 interpretations chosen on the badge. The measured geometry stays intact.
    /// Choosing an explicit target (including level) turns a linked Build back into ordinary ramps.
    var linksBuild = true
    /// What a line ramps, as chosen on the badge.
    public var rampTarget: RampTarget = .level {
        didSet { linksBuild = false }
    }
    /// What a wave asks for: swing, drunk or vibrato.
    public var feelKind: FeelKind = .swing
    /// An explicit roll rate. A written roll starts at three plays.
    public var rollRate: Int?
    /// True when a box means only this part, not a repeat to the end of the loop.
    public var partOnly = false
    /// Whether an arrow copies its source or moves it.
    public var copyMode: CopyMode = .copy
    /// On a shared canvas the tip's y is velocity. Only an explicit choice changes the destination lane.
    public var destination: String?

    /// A request for `mark`, measured as `geometry`. An arrow's source is the beat its tail is in, unless `source`
    /// says otherwise.
    public init(mark: CanvasDescription.DrawnMark, geometry: MarkGeometry, confidence: Double = 1,
                alternatives: [MarkAlternative] = [], word: String? = nil, aim: MarkAim? = nil, source: BeatSpan? = nil) {
        self.mark = mark
        self.geometry = geometry
        self.confidence = confidence
        self.alternatives = alternatives
        self.word = word
        self.aim = aim
        if case let .arrow(tail, tip) = geometry {
            let start = tail.beat.rounded(.down)
            setSource(source ?? BeatSpan(from: start, to: start + 1), tip: tip)
            if aim == nil, tip.lane != mark.primaryLane, let target = tip.lane, mark.lanes.contains(target) {
                destination = target
            }
        }
    }

    /// The request a recognized reading makes, under the id the app gave the mark.
    public init(id: String, reading: MarkReading, selection: MarkReading? = nil) {
        self.init(mark: CanvasDescription.DrawnMark(id: id, reading: reading), geometry: reading.geometry,
                  confidence: reading.confidence, alternatives: reading.alternatives)
        if case let .arrow(_, tip) = geometry, let selection, selection.kind == .box {
            setSource(BeatSpan(from: selection.region.from, to: selection.region.to), tip: tip)
            if let lane = selection.primaryLane {
                mark.lanes = [lane]
                destination = nil
                if let target = tip.lane, target != lane {
                    destination = target
                    mark.lanes.append(target)
                }
            }
        }
    }

    private mutating func setSource(_ span: BeatSpan, tip: MarkTarget) {
        source = span
        // The gate checks BOTH the source interval and the destination against the gesture.
        mark.span = BeatSpan(from: min(span.from, tip.beat), to: max(span.to, tip.beat))
    }

    /// The header the code view shows: `zigzag · hat · beats 7–8`.
    public var title: String {
        let lanes = mark.lanes.isEmpty ? "no lane" : mark.lanes.joined(separator: " + ")
        return "\(word ?? mark.kind.rawValue) · \(lanes) · beats \(format(mark.span.from.rounded(toPlaces: 2)))–\(format(mark.span.to.rounded(toPlaces: 2)))"
    }
}

extension Double {
    func rounded(toPlaces places: Int) -> Double {
        var scale = 1.0
        for _ in 0..<places { scale *= 10 }
        return (self * scale).rounded() / scale
    }
}
