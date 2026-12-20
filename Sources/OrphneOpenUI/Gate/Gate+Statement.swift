import OpenUILang

extension Gate {
    /// What is wrong with one statement taken by itself: a bad type or enum value, a missing argument, a named
    /// argument. A writer's statement can be checked this way the moment it is complete, while the rest of the
    /// patch is still streaming. Names nothing defines yet are not reported: a later statement may define them,
    /// and the whole-patch check reports the ones that stay undefined.
    ///
    /// - Parameter known: the statements it may refer to: the current program and the patch so far.
    public func issues(in statement: ProgramStatement, among known: [ProgramStatement]) -> [GateIssue] {
        guard !statement.isState, !statement.isDeletion, statement.name != "root" else { return [] }
        var issues: [GateIssue] = []
        let named = ProgramText.namedArguments(in: statement.expression)
        if !named.isEmpty {
            let list = named.map { "`\($0):`" }.joined(separator: ", ")
            issues.append(GateIssue(step: .extract, code: "named-argument", statement: statement.name,
                                    message: "arguments are positional: write the values in order, without \(list)"))
        }
        var order: [String] = []
        var byName: [String: ProgramStatement] = [:]
        for other in known + [statement] where other.name != "root" && !other.isDeletion {
            if byName[other.name] == nil { order.append(other.name) }
            byName[other.name] = other
        }
        let probe = order.compactMap { byName[$0]?.text } + ["root = [\(statement.name)]"]
        let parsed = parser.parse(LangText(probe.joined(separator: "\n")))
        let unresolved = Set(parsed.meta.unresolved)
        let waits = !unresolved.isDisjoint(with: ProgramText.references(in: statement.expression).statements)
        for error in parsed.meta.errors where error.statementId == statement.name && error.code != .noRoot {
            if error.code == .nullRequired, waits { continue }
            issues.append(GateIssue(step: .orphans, code: error.code.rawValue, statement: statement.name, path: error.path, message: error.message))
        }
        return issues
    }
}
