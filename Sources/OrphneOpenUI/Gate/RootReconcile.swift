// Gate step 2. In OpenUI's edit mode a patch that re-declares root replaces its lists, and `mergeStatements` then
// drops whatever root no longer names. So a model that forgets one reading in root's list would delete it.
// Here a patch's root is merged with the current one instead: the lists are unioned, and only `name = null`
// removes.

/// Gate step 2: merges a patch's `root` with the current one, so a writer that leaves a reading out of root's
/// lists does not delete it. Only `name = null` removes.
public enum RootReconcile {
    /// The reconciled patch, and what was kept.
    public struct Outcome: Sendable, Equatable {
        /// The patch, with a root that keeps everything the current root has unless it was deleted.
        public var patch: [ProgramStatement]
        /// What was kept that the patch's root left out, for the code view's `kept` tags.
        public var kept: [String]
        /// The same, as sentences for the gate log.
        public var notes: [String]
    }

    /// The patch with its root merged into the current root's lists.
    ///
    /// - Parameters:
    ///   - base: the current program's statements.
    ///   - patch: the patch's statements.
    ///   - rootComponent: the root component's name (`Patch`).
    public static func reconcile(base: [ProgramStatement], patch: [ProgramStatement], rootComponent: String) -> Outcome {
        let unchanged = Outcome(patch: patch, kept: [], notes: [])
        guard let baseRoot = base.last(where: { $0.name == "root" }),
              let baseLists = lists(of: baseRoot, rootComponent: rootComponent) else { return unchanged }
        let deleted = Set(patch.filter { $0.isDeletion && !$0.isState }.map(\.name))
        let patchRootIndex = patch.lastIndex(where: { $0.name == "root" && !$0.isDeletion })
        if patchRootIndex == nil, deleted.isEmpty { return unchanged }
        // A patch root that is not a plain `Patch([...], ...)` is something unusual: leave it for the parser.
        let patchLists: [[String]]
        if let patchRootIndex {
            guard let written = lists(of: patch[patchRootIndex], rootComponent: rootComponent) else { return unchanged }
            patchLists = written
        } else {
            patchLists = baseLists
        }

        var merged: [[String]] = []
        var kept: [String] = []
        for index in 0..<max(baseLists.count, patchLists.count) {
            let fromPatch = index < patchLists.count ? patchLists[index] : []
            let fromBase = index < baseLists.count ? baseLists[index] : []
            let keptHere = fromBase.filter { !fromPatch.contains($0) && !deleted.contains($0) }
            if patchRootIndex != nil { kept.append(contentsOf: keptHere) }
            merged.append((fromPatch + keptHere).filter { !deleted.contains($0) })
        }
        let root = ProgramStatement(
            name: "root",
            expression: "\(rootComponent)(\(merged.map { "[\($0.joined(separator: ", "))]" }.joined(separator: ", ")))")

        var out = patch
        if let patchRootIndex {
            out[patchRootIndex] = root
        } else {
            out.append(root)
        }
        let notes = kept.isEmpty ? [] : [
            "kept \(kept.joined(separator: ", ")) in root (the patch's root left \(kept.count == 1 ? "it" : "them") out; only `name = null` removes)"
        ]
        return Outcome(patch: out, kept: kept, notes: notes)
    }

    /// The items of each list argument of `root = Patch([...], [...], ...)`, or nil when root is not written as
    /// plain lists.
    static func lists(of root: ProgramStatement, rootComponent: String) -> [[String]]? {
        guard let arguments = ProgramText.arguments(of: root.expression, callee: rootComponent) else { return nil }
        var out: [[String]] = []
        for argument in arguments {
            guard argument.hasPrefix("["), argument.hasSuffix("]") else { return nil }
            out.append(ProgramText.splitTopLevel(String(argument.dropFirst().dropLast())))
        }
        return out
    }
}
