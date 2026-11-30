@testable import Gimmy
import XCTest

final class DraftsTests: XCTestCase {
    private func row(_ n: Int, exercise: String = "Row") -> SetRow {
        SetRow(row: n, kind: "", load: nil, reps: 10, day: "2026-11-10", routine: "Costas", exercise: exercise)
    }

    func testPauseGoesOnTheSetAndEveryPartButTheLast() {
        let style = SeriesStyle(technique: .restPause)
        let two = BlockSave.plan(first: 10, existing: 3, style: style, sets: [(40, 8), (40, 4), (40, 3)],
                                 pause: 15, rest: nil, writesRest: false)
        XCTAssertEqual(two.restCells.keys.sorted(), [10, 11], "row 12, the last part, keeps the clock's rest")
        let one = BlockSave.plan(first: 10, existing: 2, style: style, sets: [(40, 8), (40, 4)], pause: 15, rest: nil, writesRest: false)
        XCTAssertEqual(one.restCells.keys.sorted(), [10])
        let none = BlockSave.plan(first: 10, existing: 1, style: SeriesStyle(technique: .normal), sets: [(40, 8)],
                                  pause: 15, rest: nil, writesRest: false)
        XCTAssertTrue(none.restCells.isEmpty)
    }

    func testChangingThePauseCountsAsAnEdit() {
        let base = draft(for: row(5))
        var edited = base
        edited.pause = "0:10"
        XCTAssertTrue(edited.differs(from: base))
    }

    func testDraftsFollowSetsMovedToOtherRows() {
        var store = DraftStore()
        store.stash(draft(for: row(3), load: "30"))
        store.stash(draft(for: row(4), load: "40"))
        store.stash(draft(for: row(6), load: "60"))
        store.remap([3: 4, 4: 5, 5: 3])
        XCTAssertEqual(store.draft(for: row(4))?.load, "30")
        XCTAssertEqual(store.draft(for: row(4))?.row.row, 4)
        XCTAssertEqual(store.draft(for: row(5))?.load, "40")
        XCTAssertNil(store.draft(for: row(3)), "the set now on row 3 had no draft")
        XCTAssertEqual(store.draft(for: row(6))?.load, "60", "sets that didn't move keep theirs")
    }

    func testUnsavedDraftIsKeptPerSet() {
        var store = DraftStore()
        store.stash(draft(for: row(5), load: "40"))
        XCTAssertEqual(store.draft(for: row(5))?.load, "40")
        XCTAssertNil(store.draft(for: row(5, exercise: "Other")), "a different set on that row doesn't get the draft")
        XCTAssertNil(store.draft(for: row(6)))
        store.remove(5)
        XCTAssertNil(store.draft(for: row(5)))
    }

    func testDraftsFollowInsertedAndDeletedRows() {
        var store = DraftStore()
        store.stash(draft(for: row(3), load: "30"))
        store.stash(draft(for: row(5), load: "50"))
        store.shift(after: 4, by: 2)
        XCTAssertEqual(store.draft(for: row(3))?.load, "30", "rows above the insert stay")
        XCTAssertEqual(store.draft(for: row(7))?.load, "50")
        XCTAssertEqual(store.draft(for: row(7))?.row.row, 7)
        XCTAssertNil(store.draft(for: row(5)))

        store.removeAndShift(3)
        XCTAssertNil(store.draft(for: row(3)))
        XCTAssertEqual(store.draft(for: row(6))?.load, "50")
    }

    func testDraftDiffersOnlyWhenSomethingChanged() {
        let base = draft(for: row(5), load: "40")
        XCTAssertFalse(base.differs(from: base))
        var changed = base
        changed.reps = "8"
        XCTAssertTrue(changed.differs(from: base))
        var withPart = base
        withPart.minis = [MiniSet(load: "40", reps: "3")]
        XCTAssertTrue(withPart.differs(from: base))
    }

    func testRestPausePartsEndTheChain() {
        let style = SeriesStyle(technique: .restPause)
        XCTAssertEqual(style.kinds(parts: 2), [SetKind.restPause, SetKind.restPause, ""])
        XCTAssertEqual(style.kinds(parts: 1), [SetKind.restPause, ""])
        XCTAssertEqual(style.kinds(parts: 0), [SetKind.restPause], "alone it would continue into the next set")
        XCTAssertEqual(ChainParts.suggestedReps(after: 8), 3)
        XCTAssertEqual(ChainParts.suggestedReps(after: 1), 1)
    }

    func testPlateControls() {
        XCTAssertEqual(WeightUnit.plates.defaultStep(for: 7), 1)
        XCTAssertEqual(WeightUnit.plates.defaultStep(for: nil), 1)
        XCTAssertEqual(WeightUnit.plates.cardAdds, [1, 2, 3, 4, 5])
        XCTAssertEqual(WeightUnit.allCases.map(\.toggleTitle), ["KG", "LBS", "PLACAS"])
        XCTAssertEqual(WeightUnit.allCases.map(\.kgFactor), [1, WeightUnit.poundInKg, 4.5])
    }

    func testDropPartsEndTheChain() {
        XCTAssertEqual(SeriesStyle(technique: .dropset).kinds(parts: 2), [SetKind.drop, SetKind.drop, ""],
                       "the drops continue the series, the last one closes it")
        XCTAssertEqual(ChainParts.defaultPause(SetKind.drop), 10)
        XCTAssertEqual(ChainParts.defaultPause(SetKind.restPause), 15)
    }

    func testDropLoadTakesAboutAFifthOffOnTheUnitStep() {
        XCTAssertEqual(ChainParts.dropLoad(after: 60, unit: .kg), 47.5)
        XCTAssertEqual(ChainParts.dropLoad(after: 25, unit: .kg), 20)
        XCTAssertEqual(ChainParts.dropLoad(after: 10, unit: .kg), 8, "light loads step by 1 kg")
        XCTAssertEqual(ChainParts.dropLoad(after: 45, unit: .lb), 35)
        XCTAssertEqual(ChainParts.dropLoad(after: 0, unit: .kg), 0)
        XCTAssertEqual(ChainParts.dropLoad(after: 10, unit: .plates), 8, "whole plates")
        XCTAssertEqual(ChainParts.dropLoad(after: 3, unit: .plates), 2)
    }

    func testNewPartStartsFromTheOneBefore() {
        let drop = ChainParts.nextPart(kind: SetKind.drop, load: 50, reps: 8, first: true, unit: .kg)
        XCTAssertEqual(drop.load, 40)
        XCTAssertEqual(drop.reps, 8)
        let restPause = ChainParts.nextPart(kind: SetKind.restPause, load: 50, reps: 9, first: true, unit: .kg)
        XCTAssertEqual(restPause.load, 50)
        XCTAssertEqual(restPause.reps, 3)
        XCTAssertEqual(ChainParts.nextPart(kind: SetKind.restPause, load: 50, reps: 3, first: false, unit: .kg).reps, 3)
        XCTAssertNil(ChainParts.nextPart(kind: SetKind.drop, load: nil, reps: 8, first: true, unit: .kg).load,
                     "no load typed yet: the drop's load stays empty")
    }

    func testPartLabelsSummariesAndRepsChips() {
        XCTAssertEqual(ChainParts.label(serie: "3", part: nil), "3")
        XCTAssertEqual(ChainParts.label(serie: "3", part: 0), "3.1")
        XCTAssertEqual(ChainParts.label(serie: "", part: 1), "•.2")
        XCTAssertEqual(ChainParts.summary(load: "47,5", reps: "8"), "47,5×8")
        XCTAssertEqual(ChainParts.summary(load: " ", reps: ""), "—×—")
        XCTAssertEqual(ChainParts.repsChips(kind: SetKind.restPause, editingPart: true), [2, 3, 4, 5, 6])
        XCTAssertEqual(ChainParts.repsChips(kind: SetKind.restPause, editingPart: false), [6, 8, 10, 12, 15],
                       "the set itself keeps the usual chips")
        XCTAssertEqual(ChainParts.repsChips(kind: SetKind.drop, editingPart: true), [6, 8, 10, 12, 15])
    }

    func testDropWrittenInOneSaveNumbersAsOneSeries() {
        let kinds = SeriesStyle(technique: .dropset).kinds(parts: 2)
        let rows = [registroRow("10/11/2026", "Costas", "Row", load: 50, reps: 10)]
            + kinds.map { registroRow("10/11/2026", "Costas", "Row", kind: $0, load: 40, reps: 8) }
            + [registroRow("10/11/2026", "Costas", "Row", load: 50, reps: 10)]
        XCTAssertEqual(makeLedger(registro: rows).rows.map(\.serie), ["1", "2", "2.1", "2.2", "3"])
    }

    func testRestPauseToFailureWrittenInOneSaveNumbersAsOneSeries() {
        let kinds = SeriesStyle(technique: .restPause, toFailure: true).kinds(parts: 2)
        XCTAssertEqual(kinds.last, SetKind.failure, "the last part goes to failure")
        let rows = [registroRow("10/11/2026", "Costas", "Row", load: 40, reps: 10)]
            + kinds.map { registroRow("10/11/2026", "Costas", "Row", kind: $0, load: 40, reps: 4) }
            + [registroRow("10/11/2026", "Costas", "Row", load: 40, reps: 10)]
        XCTAssertEqual(makeLedger(registro: rows).rows.map(\.serie), ["1", "2", "2.1", "2.2", "3"])
    }

    func testSwitchingTheTechniqueAddsOrTakesOutParts() {
        var d = draft(for: row(5), load: "50")
        d.setTechnique(.restPause, pause: "0:15")
        XCTAssertEqual(d.kind, SetKind.restPause)
        XCTAssertEqual(d.minis.map(\.load), ["50"], "a rest-pause part repeats the load")
        XCTAssertEqual(d.minis.map(\.reps), ["3"], "about a third of the reps")
        XCTAssertEqual(d.pause, "0:15")
        XCTAssertTrue(d.undoesBlock(.normal))
        XCTAssertTrue(d.undoesBlock(.warmup))
        XCTAssertFalse(d.undoesBlock(.dropset), "a drop keeps the parts")

        d.setTechnique(.dropset, pause: "0:10")
        XCTAssertEqual(d.kind, SetKind.drop)
        XCTAssertEqual(d.minis.count, 1)
        XCTAssertEqual(d.pause, "0:15", "a pause already set stays")
        d.addPart()
        XCTAssertEqual(d.minis.last?.load, "40", "a drop takes about 20 % off the part before")
        XCTAssertEqual(d.minis.last?.reps, "3")

        d.toFailure = true
        XCTAssertEqual(d.style, SeriesStyle(technique: .dropset, toFailure: true))
        d.setTechnique(.warmup, pause: "")
        XCTAssertEqual(d.kind, SetKind.warmup)
        XCTAssertTrue(d.minis.isEmpty)
        XCTAssertFalse(d.toFailure, "warm-ups don't go to failure")
        XCTAssertFalse(d.undoesBlock(.normal))
    }

    func testAnEditNotSavedCanBeUndone() {
        var store = DraftStore()
        var logged = row(5)
        logged.load = 40
        let saved = draft(for: logged, load: "40")
        XCTAssertNil(store.unsaved(saved), "nothing typed")

        var edited = saved
        edited.load = "45"
        store.stash(edited)
        XCTAssertEqual(store.unsaved(saved)?.load, "45", "a logged set keeps its unsaved edit until it is saved or undone")

        store.stash(saved)
        XCTAssertNil(store.unsaved(saved), "typing the saved values back is no change")

        store.stash(edited)
        store.remove(5)
        XCTAssertNil(store.unsaved(saved), "undone: back to what the sheet holds")
    }

    func testGoingToFailureCountsAsAnEdit() {
        let base = draft(for: row(5), load: "40")
        var failure = base
        failure.toFailure = true
        XCTAssertTrue(failure.differs(from: base))
    }
}
