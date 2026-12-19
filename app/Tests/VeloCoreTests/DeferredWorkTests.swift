import Foundation
import Testing
@testable import VeloCore

@Suite struct DeferredWorkTests {
    private func work(_ steps: String...) -> DeferredWork<String> {
        var work = DeferredWork<String>()
        steps.forEach { work.add($0) }
        return work
    }

    @Test func waitsForControl() {
        var work = work("a", "b")
        #expect(work.next(isControlled: true, now: 0) == nil)  // not connected
        work.connected(now: 10)
        #expect(work.next(isControlled: false, now: 14.9) == nil)
        #expect(work.next(isControlled: true, now: 14.9) == "a")
        // Once begun it goes on, also while the mode is changing.
        work.finished("a")
        #expect(work.next(isControlled: false, now: 15) == "b")
    }

    @Test func goesOnWithoutControlInTheEnd() {
        var work = work("a")
        work.connected(now: 10)
        #expect(work.next(isControlled: false, now: 15) == "a")
    }

    @Test func handsOutOneStepAtATime() {
        var work = work("a", "b")
        work.connected(now: 0)
        #expect(work.next(isControlled: true, now: 0) == "a")
        #expect(work.next(isControlled: true, now: 1) == nil)
        work.finished("b")  // another answer
        #expect(work.next(isControlled: true, now: 1) == nil)
        work.addFirst("c")
        work.finished("a")
        #expect(work.next(isControlled: true, now: 1) == "c")
        work.finished("c")
        #expect(work.next(isControlled: true, now: 1) == "b")
        work.finished("b")
        #expect(work.next(isControlled: true, now: 1) == nil)
    }

    @Test func givesUpOnAStepWithoutAnAnswer() {
        var work = work("a", "b")
        work.connected(now: 0)
        #expect(work.next(isControlled: true, now: 0) == "a")
        #expect(work.next(isControlled: true, now: 4.9) == nil)
        #expect(work.next(isControlled: true, now: 5) == "b")
        // Its late answer does not end the step after it.
        work.finished("a")
        #expect(work.next(isControlled: true, now: 6) == nil)
    }
}
