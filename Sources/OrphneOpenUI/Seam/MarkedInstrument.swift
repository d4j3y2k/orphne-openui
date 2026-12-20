import Foundation

/// An instrument together with the mark-pen marks drawn over it.
///
/// The marks belong to the OpenUI layer, not to the instrument: the instrument knows its lanes and hits, and
/// the layer knows which marks were drawn with the mark pen and what each was measured as. This wraps any
/// `FreehandInstrumentAPI` and adds the layer's marks to what `describe` reports, so the gate can hold a
/// reading to the mark it names. Everything else goes straight through.
@MainActor
public final class MarkedInstrument: FreehandInstrumentAPI {
    /// The instrument this wraps.
    public let base: any FreehandInstrumentAPI
    /// The drawn marks, oldest first.
    public private(set) var marks: [CanvasDescription.DrawnMark]

    /// Wraps `base`, with the marks drawn so far.
    public init(_ base: any FreehandInstrumentAPI, marks: [CanvasDescription.DrawnMark] = []) {
        self.base = base
        self.marks = marks
    }

    /// Adds a mark, or replaces the one with the same id.
    public func add(_ mark: CanvasDescription.DrawnMark) {
        marks.removeAll { $0.id == mark.id }
        marks.append(mark)
    }

    /// Undo of a removal puts the old mark back in drawing order.
    public func restore(_ mark: CanvasDescription.DrawnMark, at index: Int) {
        remove(id: mark.id)
        marks.insert(mark, at: min(max(0, index), marks.endIndex))
    }

    /// Removes the mark with this id, if there is one.
    public func remove(id: String) { marks.removeAll { $0.id == id } }

    public func describe(section: UUID) -> CanvasDescription {
        var description = base.describe(section: section)
        let own = Set(marks.map(\.id))
        description.marks = description.marks.filter { !own.contains($0.id) } + marks
        return description
    }

    public func availableTargets(lane: String) -> [Target] { base.availableTargets(lane: lane) }
    public func validate(_ config: FreehandConfig, section: UUID) -> [FreehandIssue] { base.validate(config, section: section) }
    public func preview(_ config: FreehandConfig, section: UUID) -> [HitSummary] { base.preview(config, section: section) }
    public func apply(_ config: FreehandConfig, section: UUID, at moment: ApplyMoment) throws { try base.apply(config, section: section, at: moment) }
    public func setControl(_ id: String, value: Double) { base.setControl(id, value: value) }
    public func addableLanes(section: UUID) -> [String] { base.addableLanes(section: section) }
    public func addLane(named name: String, section: UUID) throws { try base.addLane(named: name, section: section) }
    @discardableResult
    public func removeLane(named name: String, section: UUID) -> Bool { base.removeLane(named: name, section: section) }
    public func drawingLane(section: UUID) -> String? { base.drawingLane(section: section) }
    public func canvasControls(section: UUID) -> [CanvasControl] { base.canvasControls(section: section) }
    /// The base instrument's controls as they stand where `mark` was drawn: the part under it, for an instrument
    /// whose lanes have parts of their own.
    public func canvasControls(section: UUID, under mark: CanvasDescription.DrawnMark) -> [CanvasControl] {
        base.canvasControls(section: section, under: mark)
    }
}
