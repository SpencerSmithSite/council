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

/// Whether the reader read a chapter to its end: the page settled on the
/// section after the one it last settled on, by reading on, not by a jump
/// from the contents. The widgets' streak counts such a day as read.
public struct ChapterReading: Sendable {
    private var last: Int?
    private var jumps = 0

    public init() {}

    /// A jump from the contents has begun: nothing that settles until it
    /// lands counts, even the next chapter.
    public mutating func jumpBegan() {
        jumps += 1
        last = nil
    }

    /// The jump has landed on `index`, which becomes where reading on is
    /// measured from, whether or not the page settled there first. Nil when
    /// the reader scrolled away before it landed: reading on is then
    /// measured from wherever the page next settles.
    public mutating func jumpLanded(at index: Int?) {
        jumps = max(jumps - 1, 0)
        if jumps == 0 { last = index }
    }

    /// The page settled on `index`. Returns whether a chapter was read to
    /// its end to get there.
    public mutating func settled(at index: Int) -> Bool {
        guard jumps == 0 else { return false }
        defer { last = index }
        return last.map { index == $0 + 1 } ?? false
    }
}

/// When the reader's place is saved: once the page has stayed on a section
/// a moment, so a fling past fifty chapters doesn't write fifty times.
public enum ReadingPlace {
    /// Waits `pause`, then gives the section the page is on *now*
    /// (`current`), not the one it was on when the wait began; nil if the
    /// wait was cancelled.
    ///
    /// A reader opened from a link reported the sections the lazy stack
    /// passed on the way (October) and the one it landed on (20 December)
    /// in the same frame. The wait begun for October was the one that ran,
    /// and the landing changed nothing after it, so October was saved as
    /// the place, and Read Aloud began there.
    @MainActor
    public static func settled(after pause: Duration, current: () -> Int?) async -> Int? {
        do { try await Task.sleep(for: pause) } catch { return nil }
        return current()
    }
}
