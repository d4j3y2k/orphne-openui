extension RampTarget {
    var performerName: String { self == .lpf ? "filter" : rawValue }
}

extension W0Templates {
    /// Same mark, same instrument and geometry, another interpretation. The current
    /// action can differ from the template after a fader move or a writer refinement.
    public static func verbChoices(of request: MarkRequest, current: FreehandOp.Action? = nil) -> [Rereading] {
        func option(_ label: String, _ edit: (inout MarkRequest) -> Void) -> Rereading {
            var next = request
            edit(&next)
            return Rereading(label: label, request: next)
        }
        guard request.isWrittenRoll else { return [] }
        var active = request.rollRate ?? 3
        if case let .stutter(rate) = current { active = rate }
        return (2...4).filter { $0 != active }.map { rate in
            option("roll ×\(rate)") { $0.rollRate = rate }
        }
    }
}
