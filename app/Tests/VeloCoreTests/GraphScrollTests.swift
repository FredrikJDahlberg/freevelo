import Testing
@testable import VeloCore

@Suite struct GraphScrollTests {
    /// A 10 minute warm up, forty pairs of 30 and 15 seconds, and a 10 minute cool down.
    private let intervals: [Double] =
        [600] + (0..<80).map { $0.isMultiple(of: 2) ? 30 : 15 } + [600]

    @Test func fitsAWorkoutOfLongSteps() {
        let graph = GraphScroll(stepSeconds: [300, 900, 600, 600, 300], viewWidth: 500)
        #expect(!graph.scrolls)
        #expect(graph.contentWidth == 500)
    }

    @Test func stretchesAWorkoutOfManyShortSteps() {
        let graph = GraphScroll(stepSeconds: intervals, viewWidth: 500)
        #expect(graph.scrolls)
        // 3000 s at 6 points for each 15 s.
        #expect(graph.contentWidth == 1200)
    }

    @Test func aLoneSprintDoesNotStretchTheGraph() {
        let graph = GraphScroll(stepSeconds: [600, 600, 10, 600, 600], viewWidth: 500)
        #expect(!graph.scrolls)
    }

    @Test func limitsTheStretch() {
        let graph = GraphScroll(stepSeconds: Array(repeating: 5, count: 1000), viewWidth: 500)
        #expect(graph.contentWidth == 500 * GraphScroll.maximumStretch)
    }

    @Test func leavesASlightOverflowToFit() {
        // 90 steps want 540 points, 8 % more than there are.
        let graph = GraphScroll(stepSeconds: Array(repeating: 30, count: 90), viewWidth: 500)
        #expect(!graph.scrolls)
    }

    @Test func copesWithNoWidthOrSteps() {
        #expect(!GraphScroll(stepSeconds: [], viewWidth: 500).scrolls)
        let narrow = GraphScroll(stepSeconds: intervals, viewWidth: 0)
        #expect(!narrow.scrolls)
        #expect(narrow.offset(cursor: 10) == 0)
    }

    @Test func keepsTheCursorInView() {
        let graph = GraphScroll(stepSeconds: intervals, viewWidth: 500)
        for x in stride(from: 0, through: graph.contentWidth, by: 1) {
            let offset = graph.offset(cursor: x)
            #expect(offset >= 0 && offset <= graph.contentWidth - graph.viewWidth)
            #expect(x >= offset && x <= offset + graph.viewWidth)
        }
    }

    @Test func movesOnEveryHalfWidth() {
        let graph = GraphScroll(stepSeconds: intervals, viewWidth: 500)
        #expect(graph.offset(cursor: 0) == 0)
        #expect(graph.offset(cursor: 249) == 0)
        #expect(graph.offset(cursor: 250) == 125)
        #expect(graph.offset(cursor: 499) == 125)
        #expect(graph.offset(cursor: 500) == 375)
        // No further than the end of the graph.
        #expect(graph.offset(cursor: 5000) == 700)
    }

    @Test func staysPutWhenTheGraphFits() {
        let graph = GraphScroll(stepSeconds: [300, 900, 300], viewWidth: 500)
        #expect(graph.offset(cursor: 450) == 0)
    }
}

@Suite struct GraphScrollOverrunTests {
    @Test func graphGrowsAtTheSameScalePastItsEstimate() {
        let fit = GraphScroll(stepSeconds: [300], viewWidth: 500)
        #expect(!fit.scrolls)
        let run = fit.extended(estimate: 300, to: 600)
        #expect(run.contentWidth == 1000)
        #expect(run.scrolls)
        #expect(fit.extended(estimate: 300, to: 200) == fit)
    }
}
