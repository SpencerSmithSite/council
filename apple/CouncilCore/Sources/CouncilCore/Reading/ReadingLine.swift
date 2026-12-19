import Foundation

/// Which section of a continuous reader is the one being read: the one that
/// runs across a line a hair below the top of the visible area.
///
/// The reader used to learn this from each section reporting the moment it
/// *began* to straddle the line. That missed a section that was already
/// straddling it when its neighbours changed height (text arriving for
/// sections that stood in at an estimated height): one above could cross
/// the line for a moment, report itself, and the section really at the top
/// never reported again. The title bar then named a section well above the
/// one on screen (the Prayer Book's "Morning Prayer (part 2)" over Evening
/// Prayer). Deciding from every section's current span, each time any of
/// them moves, cannot go stale that way.
public enum ReadingLine {
    /// Where a laid-out section sits, top and bottom, measured from the top
    /// of the visible area (negative above it).
    public struct Span: Equatable, Sendable {
        public var top: Double
        public var bottom: Double
        public init(top: Double, bottom: Double) {
            self.top = top
            self.bottom = bottom
        }
    }

    /// The section at `line`: the one whose span runs across it, else (the
    /// line falls in a gap, mid-layout) the lowest one that starts above it.
    /// Nil when every section laid out starts below the line, so the caller
    /// keeps what it had. Where spans overlap for a frame during layout,
    /// the lower start wins, being the later section.
    public static func section<ID: Hashable>(at line: Double, in spans: [ID: Span]) -> ID? {
        var across: (id: ID, top: Double)?
        var above: (id: ID, top: Double)?
        for (id, span) in spans where span.top <= line {
            if span.bottom > line, across.map({ span.top > $0.top }) ?? true {
                across = (id, span.top)
            }
            if above.map({ span.top > $0.top }) ?? true {
                above = (id, span.top)
            }
        }
        return across?.id ?? above?.id
    }
}
