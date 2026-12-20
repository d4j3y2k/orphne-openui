import Foundation

extension MarkRecognizer {
    /// One open gesture. Append only new samples, including coalesced Pencil samples.
    /// A nil result means keep the previous preview. End each stroke immediately,
    /// then reset when the gesture closes or is cancelled.
    public struct Preview: Sendable {
        /// The shortest time between two frames while the Pencil moves, in seconds.
        public static let interval: TimeInterval = 0.1
        private var lastUpdate: TimeInterval?
        private var completed: [MarkStroke] = []
        private var current: [MarkPoint] = []

        /// A preview with nothing drawn yet.
        public init() {}

        /// A value snapshot that can be read off the drawing thread. The points
        /// accumulated between updates are retained, including those at sharp turns.
        public struct Frame: Sendable {
            fileprivate let strokes: [MarkStroke]
            /// The newest sample.
            public let lastPoint: MarkPoint
            /// True when the frame was made as a stroke ended.
            public let strokeEnded: Bool

            /// Use the final recognizer's grouping and confidence floor, including
            /// a second stroke that turns a line into an arrow or X.
            public func reading(in canvas: MarkCanvas) -> MarkReading? {
                MarkRecognizer.recognize(strokes, in: canvas).last
            }
        }

        /// The clock is monotonic seconds. Lifting the Pencil always bypasses the
        /// throttle, even when it supplies no new samples.
        public mutating func append(_ samples: some Collection<MarkPoint>, strokeEnded: Bool = false,
                                    at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Frame? {
            guard strokeEnded || !samples.isEmpty else { return nil }
            current.append(contentsOf: samples)
            guard let last = current.last else { return nil }
            if !strokeEnded, let lastUpdate, time - lastUpdate + 1e-9 < Self.interval { return nil }
            lastUpdate = time
            let stroke = MarkStroke(points: current)
            if strokeEnded {
                completed.append(stroke)
                current = []
            }
            return Frame(strokes: strokeEnded ? completed : completed + [stroke], lastPoint: last, strokeEnded: strokeEnded)
        }

        /// Forgets the gesture: call it when the gesture closes or is cancelled.
        public mutating func reset() {
            self = Self()
        }
    }
}
