import Foundation

/// How wide to draw a workout graph whose short steps would be too narrow to read, and how far to
/// move it during a ride. Widths are in points.
public struct GraphScroll: Equatable, Sendable {
    /// The width wanted for the shorter steps.
    public static let stepWidth = 6.0
    /// The most the graph is stretched, as a multiple of the width on screen.
    public static let maximumStretch = 6.0
    /// A graph that would be stretched less than this is left to fit.
    public static let minimumStretch = 1.15

    public let viewWidth: Double
    public let contentWidth: Double

    /// For steps of the given lengths in seconds, shown `viewWidth` wide. The step a quarter of
    /// the way up from the shortest decides, so that a lone sprint does not stretch the graph.
    public init(stepSeconds: [TimeInterval], viewWidth: Double) {
        self.viewWidth = viewWidth
        let sorted = stepSeconds.sorted()
        guard !sorted.isEmpty, viewWidth > 0 else {
            contentWidth = viewWidth
            return
        }
        let short = max(sorted[(sorted.count - 1) / 4], 1)
        let stretch = sorted.reduce(0, +) / short * Self.stepWidth / viewWidth
        contentWidth = stretch < Self.minimumStretch
            ? viewWidth : viewWidth * min(stretch, Self.maximumStretch)
    }

    public init(viewWidth: Double, contentWidth: Double) {
        self.viewWidth = viewWidth
        self.contentWidth = max(contentWidth, viewWidth)
    }

    /// The same scale, for a workout that has run on to `seconds` from `estimate`: the graph
    /// grows to the right instead of being squeezed, and so scrolls.
    public func extended(estimate: TimeInterval, to seconds: TimeInterval) -> GraphScroll {
        guard seconds > estimate, estimate > 0 else { return self }
        return GraphScroll(viewWidth: viewWidth, contentWidth: contentWidth * seconds / estimate)
    }

    public var scrolls: Bool { contentWidth > viewWidth }

    /// How far to move the graph to the left for a cursor at `x`. It changes every half width,
    /// and keeps the cursor in the middle half of the view, except near the ends.
    public func offset(cursor x: Double) -> Double {
        guard scrolls else { return 0 }
        let page = (max(x, 0) / (viewWidth / 2)).rounded(.down)
        return min(max((2 * page - 1) * viewWidth / 4, 0), contentWidth - viewWidth)
    }
}
