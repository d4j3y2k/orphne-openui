import Foundation

extension SummonRequest {
    /// A word in empty space can address the pitched instruments together.
    /// Only offer the actual control requested, and only when some visible
    /// instrument has it (a lead alone has no glide fader, for example).
    func blockSetting(for target: ControlTarget, controls: [CanvasControl]) -> CanvasControl? {
        guard lane == nil, target == .octave || target == .glide,
              setting?.target.rawValue == target.rawValue,
              let first = controls.first(where: { $0.target == target }) else { return nil }
        return CanvasControl(target, value: first.value, isDrawn: first.isDrawn)
    }
}

extension W0Templates {
    /// Preserve the other arguments as expressions, including a grid or
    /// tonal setting already tied to a performer control. The gate merges
    /// each replacement into the existing Lane statement by name.
    public static func laneSettings(_ setting: WrittenSettings.Reading, program: String,
                                    canvas: CanvasDescription) -> String? {
        let statements = ProgramText.statements(in: program)
        var lines: [String] = []
        for name in setting.lanes {
            guard let id = laneStatement(for: name, in: statements),
                  let statement = statements.first(where: { $0.name == id }),
                  var args = ProgramText.arguments(of: statement.expression, callee: "Lane"),
                  args.count >= 3 else { return nil }
            switch setting.value {
            case let .tone(key, scale):
                guard let tonal = canvas.lane(named: name)?.tonal else { return nil }
                if args.count == 3 { args.append("0") }
                if args.count == 4 {
                    guard let base = key ?? TonalKey(rawValue: tonal.key) else { return nil }
                    args.append("\"\(base.rawValue)\"")
                }
                if let key { args[4] = "\"\(key.rawValue)\"" }
                if let scale {
                    if args.count == 5 { args.append("") }
                    args[5] = "\"\(scale.rawValue)\""
                }
            case let .grid(grid, amount):
                if let grid { args[1] = "\"\(grid.rawValue)\"" }
                if let amount {
                    guard amount.isFinite, (0...1).contains(amount) else { return nil }
                    if amount > 0, args[1] == "\"free\"" { args[1] = "\"sixteenth\"" }
                    args[2] = String(amount)
                }
            default: return nil
            }
            lines.append("\(id) = Lane(\(args.joined(separator: ", ")))")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// A W0 disclosure control owns the floating editor. Dismissing it removes
    /// the panel and its binding but keeps the setting. Undo restores the
    /// previous program, including the lane arguments, as one step.
    static func settingsPanel(_ setting: WrittenSettings.Reading, for request: SummonRequest,
                              program: String, canvas: CanvasDescription, controls: [CanvasControl] = []) -> SummonPatch? {
        let statements = ProgramText.statements(in: program)
        let id = request.mark.id
        let digits = id.filter(\.isNumber)
        let earlier = statements.first { ProgramText.arguments(of: $0.expression, callee: "Panel")?.first == "[\"\(id)\"]" }
        let taken = Set(statements.map(\.name))
        let panel = earlier?.name ?? fresh("p\(digits)", taken: taken)
        let title = setting.target.rawValue
        let variable = fresh("$show\(title.capitalized)\(digits)", taken: taken)
        var lines: [String] = []
        if let earlier { lines += variables(usedOnlyBy: earlier, in: statements).map { "\($0) = null" } }
        if setting.control == .faders {
            // A shared panel keeps independent starting values and bindings.
            // A written number updates all of them in the same undo step.
            guard let target = ControlTarget(rawValue: title) else { return nil }
            var fields: [String] = [], bindings: [String] = []
            for name in request.mark.lanes {
                guard let lane = laneStatement(for: name, in: statements),
                      let own = controls.first(where: { $0.lane == name && $0.target == target && !$0.isDrawn }) else { continue }
                let binding = fresh("$\(title)\(digits)_\(fields.count)", taken: taken)
                let value = request.value?.resolved(for: target).value ?? own.value
                lines.append("\(binding) = \(format(value))")
                bindings.append(binding)
                fields.append("Fader(\(String(reflecting: name)), \"\(title)\", \(binding), \(lane))")
            }
            guard !fields.isEmpty else { return nil }
            lines += ["\(panel) = Panel([\"\(id)\"], \"\(title)\", [\(fields.joined(separator: ", "))])",
                      "root = \(OrphneLibrary.rootName)([], [], [], [], [\(panel)])"]
            return SummonPatch(text: lines.joined(separator: "\n"), panel: panel,
                               targets: Array(repeating: target, count: fields.count), variables: bindings, summary: title)
        }
        // The host's canvas stores grid and tap length on the instrument.
        // Only the scale edits the section's Lane, which may span several blocks.
        if setting.target == .scale, setting.value != .open {
            // A word may address several chips. A mixed selection can have
            // fewer pitched lanes than chips, but must never affect a third lane.
            guard request.mark.lanes.isEmpty || Set(setting.lanes).isSubset(of: request.mark.lanes),
                  let patch = laneSettings(setting, program: program, canvas: canvas) else { return nil }
            lines.append(patch)
        }
        let heading: String
        if case .field(let field) = setting.value, field.target == setting.target { heading = field.rawValue }
        else { heading = title }
        lines += ["\(variable) = true", "\(panel) = Panel([\"\(id)\"], \"\(heading)\", [Toggle(\"Show \(heading)\", \(variable))])",
                  "root = \(OrphneLibrary.rootName)([], [], [], [], [\(panel)])"]
        return SummonPatch(text: lines.joined(separator: "\n"), panel: panel, targets: [],
                           variables: [variable], summary: heading)
    }
}
