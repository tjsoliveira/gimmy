@testable import Gimmy
import XCTest

/// A drop or rest-pause is one series: read, edited, written and planned as a whole.
final class BlocksTests: XCTestCase {
    private let RP = SetKind.restPause, D = SetKind.drop, F = SetKind.failure, W = SetKind.warmup

    /// Last week a rest-pause to failure with a 15 s pause; today the same workout, copied and not logged yet.
    private func ledger() -> Ledger {
        makeLedger(registro: [
            registroRow("03/11/2026", "Costas", "Row", load: 40, reps: 10),                                    // 2
            registroRow("03/11/2026", "Costas", "Row", kind: RP, load: 40, reps: 8, restSeconds: 15),          // 3
            registroRow("03/11/2026", "Costas", "Row", kind: RP, load: 40, reps: 4, restSeconds: 15),          // 4
            registroRow("03/11/2026", "Costas", "Row", kind: F, load: 40, reps: 3, restSeconds: 90),           // 5
            registroRow("10/11/2026", "Costas", "Row", load: 45, reps: 10),                                    // 6
            registroRow("10/11/2026", "Costas", "Row", kind: RP, load: nil, reps: 8),                          // 7
            registroRow("10/11/2026", "Costas", "Row", kind: RP, load: nil, reps: 4),                          // 8
            registroRow("10/11/2026", "Costas", "Row", kind: F, load: nil, reps: 3),                           // 9
            registroRow("10/11/2026", "Costas", "Pulldown", kind: D, load: nil, reps: 10),                     // 10
        ])
    }

    func testStyleReadsAndWritesColumnD() {
        let single = SeriesStyle(kinds: [F])
        XCTAssertEqual(single, SeriesStyle(technique: .normal, toFailure: true), "Falha alone is a normal set to failure")
        XCTAssertEqual(single.kinds(parts: 0), [F])
        XCTAssertEqual(single.title, "Até a falha")
        XCTAssertNil(single.captionType, "a single set to failure shows only the red notice")

        let restPause = SeriesStyle(kinds: [RP, RP, F])
        XCTAssertEqual(restPause, SeriesStyle(technique: .restPause, toFailure: true))
        XCTAssertEqual(restPause.kinds(parts: 2), [RP, RP, F], "only the last part goes to failure")
        XCTAssertEqual(restPause.kinds(parts: 3), [RP, RP, RP, F])
        XCTAssertEqual(restPause.title, "Rest-pause até a falha")
        XCTAssertEqual(restPause.captionType, "REST-PAUSE", "the type keeps its color, the notice follows in red")
        XCTAssertEqual(SeriesStyle(technique: .normal).captionType, "NORMAL")

        XCTAssertEqual(SeriesStyle(kinds: [D, ""]), SeriesStyle(technique: .dropset))
        XCTAssertEqual(SeriesStyle(technique: .failure), SeriesStyle(technique: .normal, toFailure: true))
        XCTAssertEqual(SeriesStyle(technique: .warmup, toFailure: true).kinds(parts: 0), [W], "warm-ups don't go to failure")
        XCTAssertEqual(SeriesStyle(technique: .normal).kinds(parts: 2), [""], "parts only count for a drop or rest-pause")
        XCTAssertEqual(SeriesStyle.techniques, [.warmup, .normal, .dropset, .restPause], "Falha is a mark, not a type")
    }

    func testTheSeriesOfARowIsTheSetWithItsParts() {
        let l = ledger()
        XCTAssertEqual(l.row(8).map { l.block(of: $0).map(\.row) }, [7, 8, 9], "a part opens its whole series")
        XCTAssertEqual(l.row(7).map { l.block(of: $0).map(\.row) }, [7, 8, 9])
        XCTAssertEqual(l.row(6).map { l.block(of: $0).map(\.row) }, [6])
        XCTAssertEqual(l.row(10).map { l.block(of: $0).map(\.row) }, [10], "another exercise starts its own series")

        let today = l.sessionRows(day: "2026-11-10", routine: "Costas").filter { $0.exercise == "Row" }
        XCTAssertEqual(SeriesRows.split(today).map { $0.rows.map(\.row) }, [[6], [7, 8, 9]])
    }

    func testEditorOpensTheWholeSeriesOnTheTappedPart() throws {
        let l = ledger()
        let d = l.blockDraft(for: try XCTUnwrap(l.row(8)), day: "2026-11-10")
        XCTAssertEqual(d.row.row, 7, "the draft belongs to the set")
        XCTAssertEqual(d.kind, RP)
        XCTAssertTrue(d.toFailure, "the last part was Falha")
        XCTAssertEqual(d.load, "40", "last time's load")
        XCTAssertEqual(d.reps, "8")
        XCTAssertEqual(d.minis.map(\.load), ["40", "40"], "each part from the same part last time")
        XCTAssertEqual(d.minis.map(\.reps), ["4", "3"], "the reps the workout was copied with")
        XCTAssertEqual(d.pause, "0:15", "the pause recorded last time")
        XCTAssertEqual(d.openPart, 0, "row 8 is the first part")
        XCTAssertEqual(d.rest, "")
    }

    func testADropAloneGetsAPartAndASingleSetHasNone() throws {
        let l = ledger()
        let drop = l.blockDraft(for: try XCTUnwrap(l.row(10)), day: "2026-11-10")
        XCTAssertEqual(drop.kind, D)
        XCTAssertEqual(drop.minis.map(\.reps), ["10"], "a drop with no part gets one, so it can't swallow the next set")
        XCTAssertEqual(drop.pause, "0:10", "no history: 10 s for a drop")
        XCTAssertNil(drop.openPart)

        let single = l.blockDraft(for: try XCTUnwrap(l.row(6)), day: "2026-11-10")
        XCTAssertEqual(single.kind, "")
        XCTAssertFalse(single.toFailure)
        XCTAssertTrue(single.minis.isEmpty)
        XCTAssertEqual(single.pause, "")
    }

    func testLoggingASeriesWritesItsRowsInPlace() {
        let plan = BlockSave.plan(first: 7, existing: 3, style: SeriesStyle(technique: .restPause, toFailure: true),
                                  sets: [(40, 8), (40, 4), (40, 3)], pause: 15, rest: nil, writesRest: false)
        XCTAssertFalse(plan.changesRows)
        XCTAssertEqual(plan.last, 9)
        XCTAssertEqual(plan.cells, [
            [.text(RP), .number(40), .number(8)],
            [.text(RP), .number(40), .number(4)],
            [.text(F), .number(40), .number(3)],
        ])
        XCTAssertEqual(plan.restCells, [7: .number(15.0 / 86400), 8: .number(15.0 / 86400)],
                       "the pause on the set and the first part; the clock measures the rest after the last")
    }

    func testAddingAPartInsertsARowAfterTheSeries() {
        let plan = BlockSave.plan(first: 20, existing: 2, style: SeriesStyle(technique: .dropset),
                                  sets: [(50, 8), (40, 8), (30, 8)], pause: 10, rest: nil, writesRest: false)
        XCTAssertEqual(plan.insertAfter, 21)
        XCTAssertEqual(plan.insertCount, 1)
        XCTAssertTrue(plan.deleteRows.isEmpty)
        XCTAssertEqual(plan.cells.map { $0[0] }, [.text(D), .text(D), .blank], "the old last part now continues the series")
        XCTAssertEqual(plan.restCells.keys.sorted(), [20, 21])
        XCTAssertEqual(plan.last, 22)
    }

    func testTakingOutPartsDeletesTheSeriesLastRows() {
        let fewer = BlockSave.plan(first: 20, existing: 3, style: SeriesStyle(technique: .restPause),
                                   sets: [(40, 8), (40, 4)], pause: 15, rest: nil, writesRest: true)
        XCTAssertEqual(fewer.deleteRows, [22])
        XCTAssertEqual(fewer.cells.map { $0[0] }, [.text(RP), .blank])
        XCTAssertEqual(fewer.restCells, [20: .number(15.0 / 86400), 21: .blank], "the rest after the series moves to its new last row")

        let undone = BlockSave.plan(first: 20, existing: 3, style: SeriesStyle(technique: .normal),
                                    sets: [(50, 8), (40, 8)], pause: nil, rest: 90, writesRest: true)
        XCTAssertEqual(undone.deleteRows, [21, 22], "a normal set has no parts")
        XCTAssertEqual(undone.cells, [[.blank, .number(50), .number(8)]])
        XCTAssertEqual(undone.restCells, [20: .number(90.0 / 86400)])
        XCTAssertEqual(undone.last, 20)
    }

    func testListShowsASeriesInOneLine() throws {
        let l = ledger()
        let lastWeek = SeriesRows(rows: [3, 4, 5].compactMap { l.row($0) })
        XCTAssertTrue(lastWeek.isDone)
        XCTAssertEqual(l.seriesSummary(lastWeek), "40 kg × 8 + 4 + 3")
        XCTAssertEqual(l.seriesNote(lastWeek), "pausa 0:15 · 1ª vez · desc. 1:30")

        let today = SeriesRows(rows: [7, 8, 9].compactMap { l.row($0) })
        XCTAssertFalse(today.isDone)
        XCTAssertEqual(l.seriesSummary(today), "— kg × 8 + 4 + 3", "no load until it is logged")
        XCTAssertEqual(l.seriesNote(today), "última 40×8+4+3")

        var typed = l.blockDraft(for: try XCTUnwrap(l.row(7)), day: "2026-11-10")
        typed.load = "42,5"
        typed.minis[0].load = "42,5"
        typed.minis[1].load = "42,5"
        XCTAssertEqual(l.seriesSummary(today, preset: typed), "42,5 kg × 8 + 4 + 3")
    }

    func testEverySetOfASeriesShowsItsTypeAndOnlyTheFailingOneIsMarked() throws {
        let styles = SeriesStyle.perSet([W, "", RP, RP, F, F, D, ""])
        XCTAssertEqual(styles.map(\.technique), [.warmup, .normal, .restPause, .restPause, .restPause, .normal, .dropset, .dropset],
                       "the parts of a rest-pause or drop share its type, the last one too")
        XCTAssertEqual(styles.map(\.toFailure), [false, false, false, false, true, true, false, false])

        // In the list and the history, each row shows its series' color.
        let l = ledger()
        let lastPart = WorkoutSet(row: try XCTUnwrap(l.row(5)), ledger: l)
        XCTAssertEqual(lastPart.type, .restPause, "the last part, Falha in the sheet, keeps the rest-pause color")
        XCTAssertTrue(lastPart.style.toFailure)
        XCTAssertEqual(WorkoutSet(row: try XCTUnwrap(l.row(4)), ledger: l).style, SeriesStyle(technique: .restPause))
        XCTAssertEqual(WorkoutSet(row: try XCTUnwrap(l.row(2)), ledger: l).type, .normal)

        // Before starting, too.
        let preview = l.plannedExercises(Template(rows: [
            TemplateRow(exercise: "Row", kind: RP, reps: 8), TemplateRow(exercise: "Row", kind: RP, reps: 4),
            TemplateRow(exercise: "Row", kind: "", reps: 3),
        ]), day: "2026-11-10")
        XCTAssertEqual(preview[0].rows.map(\.style), Array(repeating: SeriesStyle(technique: .restPause), count: 3))
    }

    func testSummaryShowsEachLoadWhenTheyDiffer() {
        XCTAssertEqual(SeriesText.summary(loads: [50, 40], reps: [8, 8], unit: "kg"), "50×8 → 40×8 kg")
        XCTAssertEqual(SeriesText.summary(loads: [22.5, 17.5], reps: [8, 8], unit: nil), "22,5×8→17,5×8")
        XCTAssertEqual(SeriesText.summary(loads: [40, nil], reps: [8, nil], unit: "kg"), "40×8 → —×— kg")
        XCTAssertEqual(SeriesText.summary(loads: [3, 3], reps: [10, 4], unit: "placas"), "3 placas × 10 + 4")
    }

    func testConfigurarEditsOneLinePerSeries() {
        let sets = [PlanSet(kind: W, reps: 15), PlanSet(kind: "", reps: 12),
                    PlanSet(kind: RP, reps: 8), PlanSet(kind: RP, reps: 4), PlanSet(kind: F, reps: 3),
                    PlanSet(kind: F, reps: 10), PlanSet(kind: D, reps: 8)]
        let series = PlanSeries.group(sets)
        XCTAssertEqual(series.map(\.reps), [[15], [12], [8, 4, 3], [10], [8, 8]], "a lone drop gets a part")
        XCTAssertEqual(series[2].style, SeriesStyle(technique: .restPause, toFailure: true))
        XCTAssertEqual(series[3].style, SeriesStyle(technique: .normal, toFailure: true))
        XCTAssertEqual(PlanSeries.flatten(series), Array(sets.dropLast()) + [PlanSet(kind: D, reps: 8), PlanSet(kind: "", reps: 8)])

        var s = series[1]
        s.setTechnique(.restPause)
        XCTAssertEqual(s.reps, [12, 4], "the first part: about a third of the reps")
        s.addPart()
        XCTAssertEqual(s.reps, [12, 4, 4])
        s.style.toFailure = true
        XCTAssertEqual(PlanSeries.flatten([s]).map(\.kind), [RP, RP, F])
        s.removePart()
        s.removePart()
        XCTAssertEqual(s.reps, [12, 4], "a rest-pause keeps one part")
        s.setTechnique(.normal)
        XCTAssertEqual(s.reps, [12])
        XCTAssertEqual(PlanSeries.flatten([s]), [PlanSet(kind: F, reps: 12)], "the failure mark stays on the set")
    }
}
