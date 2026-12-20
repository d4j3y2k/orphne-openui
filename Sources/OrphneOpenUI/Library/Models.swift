import OpenUI

// The structural part of a patch. These are OpenUI models: listed in the prompt like components and written by
// name, but they draw nothing and hold no state. The patch root reads them, and so does `ProgramCompiler`.
//
// The `///` summary of each type is prompt text: the model reads it with every request.

/// One instrument lane on the canvas. `name` is a lane the canvas already has, as the request spells it. The hits drawn in a lane are its instrument's: a hit's height is how hard it plays. `grid` and `snap` (0 = as drawn, 1 = on the grid) pull hits toward a grid; `swingMs` (0-100) delays off-beats. On a lane with notes (a bass, a lead) `key` and `scale` set what its drawn notes play, without changing the drawing: write `swingMs` (0) first, then either or both, e.g. `Lane("bass", "free", 0, 0, "C", $minor ? "minor" : "major")` with a Toggle bound to $minor.
@OpenUIModel
public struct Lane {
    public var name: String
    public var grid: LaneGrid
    public var snap: Double
    public var swingMs: Double?
    public var key: TonalKey?
    public var scale: TonalScale?
}

/// What one effect ink colour means, for every lane on the canvas that accepts its `target`: a mark's height, from `min` at the bottom to `max` at the top (both 0-1, min below max), sets `target`, and the value holds from a mark to the next mark of that colour (`hold` "ramp" glides instead). Inks never make hits: hits belong to their lane.
@OpenUIModel
public struct Ink {
    public var colour: InkColour
    public var target: Target
    public var min: Double
    public var max: Double
    public var hold: Hold = .step
}

/// How the drawn slices of one lane are grouped and played. The cuts themselves are drawn and never change here.
@OpenUIModel
public struct Slices {
    public var lane: Lane
    public var groups: [SliceGroup]
}

/// A set of slices, by index from 0 in time order, that share a `sound` and a `mode`.
@OpenUIModel
public struct SliceGroup {
    public var slices: [Int]
    public var sound: String?
    public var mode: SliceMode?
}
