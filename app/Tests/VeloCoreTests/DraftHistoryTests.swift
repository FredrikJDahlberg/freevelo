import Foundation
import Testing
@testable import VeloCore

@Suite struct DraftHistoryTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func history() -> DraftHistory {
        DraftHistory(WorkoutDraft(name: "A"))
    }

    /// Applies an edit, as the editor does, a number of seconds after the start.
    private func edit(
        _ history: inout DraftHistory, at seconds: TimeInterval,
        _ change: (inout WorkoutDraft) -> Void
    ) {
        var draft = history.draft
        change(&draft)
        history.record(draft, at: start + seconds)
    }

    @Test func undoesAndRedoesADeletion() {
        var history = history()
        let original = history.draft
        edit(&history, at: 0) { $0.remove($0.blocks[1].id) }
        #expect(history.undoName == "Delete Step")
        let deleted = history.draft

        history.undo()
        #expect(history.draft == original)  // with the same identities
        #expect(history.undoName == nil)
        #expect(history.redoName == "Delete Step")
        history.redo()
        #expect(history.draft == deleted)
        #expect(history.redoName == nil)
    }

    @Test func namesEachKindOfChange() {
        var history = history()
        edit(&history, at: 0) { $0.addStep() }
        #expect(history.undoName == "Add Step")
        edit(&history, at: 0) { $0.addRepeat() }
        #expect(history.undoName == "Add Repeat")
        edit(&history, at: 0) { $0.duplicate($0.blocks[0].id) }
        #expect(history.undoName == "Add Step")
        edit(&history, at: 0) { $0.move($0.blocks[0].id, by: 1) }
        // The first two blocks are copies of each other, but not the same block.
        #expect(history.undoName == "Move")
        edit(&history, at: 0) { $0.setRepeatCount($0.repeatBlocks[0].id, to: 5) }
        #expect(history.undoName == "Change Repeat Count")
        edit(&history, at: 0) { $0.move($0.blocks[0].id, toEndOf: $0.repeatBlocks[0].id) }
        #expect(history.undoName == "Move")
        edit(&history, at: 0) { $0.remove($0.repeatBlocks[0].id) }
        #expect(history.undoName == "Delete Repeat")
        edit(&history, at: 0) { $0.name = "B" }
        #expect(history.undoName == "Change Name")
    }

    @Test func mergesTypingInOneField() {
        var history = history()
        edit(&history, at: 0) { $0.name = "Ab" }
        edit(&history, at: 1) { $0.name = "Abc" }
        edit(&history, at: 2.5) { $0.name = "Abcd" }  // within 2 s of the last letter
        history.undo()
        #expect(history.draft.name == "A")
        #expect(history.undoName == nil)
    }

    @Test func aPauseOrAnotherFieldStartsANewStep() {
        var history = history()
        edit(&history, at: 0) { $0.name = "Ab" }
        edit(&history, at: 5) { $0.name = "Abc" }
        history.undo()
        #expect(history.draft.name == "Ab")

        edit(&history, at: 6) { draft in
            let id = draft.blocks[0].id
            if case .step(var step) = draft.block(id)?.content {
                step.note = "x"
                draft.setStep(id, to: step)
            }
        }
        edit(&history, at: 6.5) { $0.name = "Abz" }
        history.undo()
        #expect(history.draft.name == "Ab")
        #expect(history.undoName == "Change Step")
    }

    @Test func typingAfterUndoDoesNotMerge() {
        var history = history()
        edit(&history, at: 0) { $0.name = "Ab" }
        edit(&history, at: 5) { $0.name = "Abc" }
        history.undo()
        edit(&history, at: 5.5) { $0.name = "Abd" }
        #expect(history.redoName == nil)  // a new change drops what was undone
        history.undo()
        #expect(history.draft.name == "Ab")
    }

    @Test func aChangeTypedAndTakenBackLeavesNothingToUndo() {
        var history = history()
        edit(&history, at: 0) { $0.name = "Ab" }
        edit(&history, at: 1) { $0.name = "A" }
        #expect(history.undoName == nil)
        edit(&history, at: 1.5) { _ in }  // no change at all
        #expect(history.undoName == nil)
    }
}

@Suite struct DraftNestingTests {
    @Test func movesIntoAndOutOfRepeats() {
        var draft = WorkoutDraft()
        let step = draft.blocks[0].id
        let repeats = draft.addRepeat()
        #expect(draft.canMove(step, into: repeats))
        #expect(!draft.canMove(repeats, into: repeats))
        #expect(!draft.canMove(step, into: draft.blocks[1].id))  // not a repeat

        draft.move(step, toEndOf: repeats)
        #expect(draft.parent(of: step)?.id == repeats)
        #expect(!draft.canMove(step, into: repeats))  // already there

        draft.moveOut(step)
        #expect(draft.parent(of: step) == nil)
        #expect(draft.blocks.last?.id == step)  // just after the repeat
        draft.moveOut(step)  // already at the top
        #expect(draft.blocks.count == 4)
    }
}

@Suite struct TargetStatusTests {
    @Test func allowsFivePercentEitherSide() {
        let target = 200.0...220.0
        #expect(TargetStatus(watts: 189, target: target) == .below)
        #expect(TargetStatus(watts: 190, target: target) == .onTarget)
        #expect(TargetStatus(watts: 231, target: target) == .onTarget)
        #expect(TargetStatus(watts: 232, target: target) == .above)
    }
}
