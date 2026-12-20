// Keep ownership of pins in programs saved with a linked Build.
extension W0Templates {
    /// A pin goes with its last dependent reading, but not with just one of several badges.
    /// Derive ownership from program text so it also works after reloading and undo.
    static func buildPins(ownedBy readings: Set<String>, in statements: [ProgramStatement]) -> [ProgramStatement] {
        let variables = Set(statements.filter { readings.contains($0.name) }.flatMap { ProgramText.computedVariables(in: $0.expression) })
        guard !variables.isEmpty else { return [] }
        return statements.filter { pin in
            guard let nested = ProgramText.arguments(of: pin.expression, callee: "Pin")?.last,
                  let args = ProgramText.arguments(of: nested, callee: "Fader"), args.count == 4,
                  args[0] == "\"Build\"", args[1] == "\"hpf\"", variables.contains(args[2]) else { return false }
            return !statements.contains {
                !$0.isState && $0.name != pin.name && !readings.contains($0.name)
                    && ProgramText.references(in: $0.expression).variables.contains(args[2])
            }
        }
    }
}
