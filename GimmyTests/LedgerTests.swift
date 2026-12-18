@testable import Gimmy
import XCTest

final class LedgerTests: XCTestCase {
    func testDropAndRestPauseContinueTheSeries() {
        let kinds = ["", SetKind.drop, "", SetKind.restPause, SetKind.restPause, ""]
        let l = makeLedger(registro: kinds.map { registroRow("03/11/2026", "Costas", "Row", kind: $0, load: 40) }
            + [registroRow("03/11/2026", "Costas", "Pulldown", load: 50)])
        XCTAssertEqual(l.rows.prefix(6).map(\.serie), ["1", "2", "2.1", "3", "3.1", "3.2"])
        XCTAssertEqual(l.rows[6].serie, "1", "each exercise numbers its own sets")
        XCTAssertTrue(l.hasContinuation(l.rows[3]))
        XCTAssertFalse(l.hasContinuation(l.rows[5]))
    }

    func testRestPausePauseComesFromTheLastChainOfTheExercise() {
        let l = makeLedger(registro: [
            registroRow("05/11/2026", "Ombro", "Raise", kind: SetKind.restPause, load: 10, reps: 8, restSeconds: 20),
            registroRow("05/11/2026", "Ombro", "Raise", load: 10, reps: 4, restSeconds: 90),
            registroRow("12/11/2026", "Ombro", "Raise", kind: SetKind.restPause, load: 10, reps: 8, restSeconds: 10),
            registroRow("12/11/2026", "Ombro", "Raise", kind: SetKind.restPause, load: 10, reps: 4, restSeconds: 10),
            registroRow("12/11/2026", "Ombro", "Raise", kind: SetKind.restPause, load: 10, reps: 3, restSeconds: 121),
            registroRow("12/11/2026", "Ombro", "Press", load: 40, reps: 10),
            registroRow("16/11/2026", "Ombro", "Raise", kind: SetKind.restPause, load: 10, reps: 8, restSeconds: 30),
            registroRow("16/11/2026", "Ombro", "Raise", load: 10, reps: 4),
        ])
        XCTAssertEqual(l.lastChainPause(kind: SetKind.restPause, exercise: "Raise", before: "2026-11-16"), 10,
                       "latest chain before the day; its last part (2:01) is the rest after the set, not a pause")
        XCTAssertEqual(l.lastChainPause(kind: SetKind.restPause, exercise: "Raise", before: "2026-11-10"), 20)
        XCTAssertNil(l.lastChainPause(kind: SetKind.restPause, exercise: "Press", before: "2026-11-16"))
        XCTAssertNil(l.lastChainPause(kind: SetKind.drop, exercise: "Raise", before: "2026-11-16"), "rest-pause pauses aren't drop pauses")
    }

    func testDropPauseComesFromTheLastDropOfTheExercise() {
        let l = makeLedger(registro: [
            registroRow("12/11/2026", "Ombro", "Press", load: 60, reps: 10, restSeconds: 95),
            registroRow("12/11/2026", "Ombro", "Press", kind: SetKind.drop, load: 60, reps: 6, restSeconds: 23),
            registroRow("12/11/2026", "Ombro", "Press", kind: SetKind.failure, load: 40, reps: 10, restSeconds: 100),
            registroRow("12/11/2026", "Ombro", "Raise", kind: SetKind.drop, load: 10, reps: 8, restSeconds: 90),
        ])
        XCTAssertEqual(l.lastChainPause(kind: SetKind.drop, exercise: "Press", before: "2026-11-19"), 23)
        XCTAssertNil(l.lastChainPause(kind: SetKind.drop, exercise: "Raise", before: "2026-11-19"),
                     "a drop with nothing after it has no pause")
    }

    func testChainRestTargets() {
        XCTAssertEqual(SetKind.chainRest(SetKind.drop), 10)
        XCTAssertEqual(SetKind.chainRest(SetKind.restPause), 15)
        XCTAssertNil(SetKind.chainRest(""))
        XCTAssertTrue(SetKind.chains(SetKind.restPause))
        XCTAssertFalse(SetKind.chains(SetKind.failure))
    }

    private func twoSessions(today: [Double]) -> Ledger {
        makeLedger(registro: [
            registroRow("03/11/2026", "Costas", "Row", load: 40),
            registroRow("03/11/2026", "Costas", "Row", load: 40),
        ] + today.map { registroRow("10/11/2026", "Costas", "Row", load: $0) })
    }

    func testStatusAndRecord() {
        let up = twoSessions(today: [45, 40])
        let g = up.groups(up.sessionRows(day: "2026-11-10", routine: "Costas"))[0]
        XCTAssertEqual(up.status(g, day: "2026-11-10")?.kind, .up)
        XCTAssertEqual(up.status(g, day: "2026-11-10")?.value ?? 0, 6.7, accuracy: 0.001)
        XCTAssertTrue(up.isRecord(g, day: "2026-11-10"))

        let down = twoSessions(today: [35, 40])
        let gd = down.groups(down.sessionRows(day: "2026-11-10", routine: "Costas"))[0]
        XCTAssertEqual(down.status(gd, day: "2026-11-10")?.kind, .down)
        XCTAssertFalse(down.isRecord(gd, day: "2026-11-10"))

        let flat = twoSessions(today: [40, 40])
        let gf = flat.groups(flat.sessionRows(day: "2026-11-10", routine: "Costas"))[0]
        XCTAssertEqual(flat.status(gf, day: "2026-11-10")?.kind, .flat)

        let first = makeLedger(registro: [registroRow("03/11/2026", "Costas", "Row", load: 40)])
        let g1 = first.groups(first.sessionRows(day: "2026-11-03", routine: "Costas"))[0]
        XCTAssertEqual(first.status(g1, day: "2026-11-03")?.kind, .first)
    }

    func testASetAddedSinceLastTimeCountsAsGoingUp() throws {
        let l = makeLedger(registro: [
            registroRow("03/11/2026", "Costas", "Row", kind: SetKind.warmup, load: 20, reps: 15),
            registroRow("03/11/2026", "Costas", "Row", load: 40, reps: 10),
            registroRow("10/11/2026", "Costas", "Row", kind: SetKind.warmup, load: 20, reps: 15),
            registroRow("10/11/2026", "Costas", "Row", load: 40, reps: 10),
            registroRow("10/11/2026", "Costas", "Row", load: 40, reps: 10),
            registroRow("10/11/2026", "Costas", "Row", kind: SetKind.warmup, load: 20, reps: 15),
            registroRow("10/11/2026", "Costas", "Row", load: nil, reps: 10),
        ])
        let new = try XCTUnwrap(l.row(6))
        XCTAssertEqual(l.change(for: new)?.isNew, true)
        XCTAssertEqual(l.change(for: new)?.value ?? 0, 53.3, accuracy: 0.001, "all of the new set is an increase: 40×10")
        XCTAssertEqual(l.change(for: try XCTUnwrap(l.row(5)))?.value, 0, "the same set as last time: no change")
        XCTAssertNil(l.change(for: try XCTUnwrap(l.row(7))), "a new warm-up doesn't count")
        XCTAssertNil(l.change(for: try XCTUnwrap(l.row(8))), "not logged yet")

        let g = l.groups(l.sessionRows(day: "2026-11-10", routine: "Costas"))[0]
        XCTAssertEqual(l.status(g, day: "2026-11-10")?.kind, .up, "same sets plus a new one: the exercise went up")
        XCTAssertEqual(l.status(g, day: "2026-11-10")?.value ?? 0, 53.3, accuracy: 0.001)

        let first = makeLedger(registro: [registroRow("03/11/2026", "Costas", "Row", load: 40, reps: 10)])
        XCTAssertNil(first.change(for: try XCTUnwrap(first.row(2))), "the first time, nothing is new: it's all 1ª vez")
    }

    func testWarmupsNeverCountAsRecordsOrVolume() {
        let l = makeLedger(registro: [
            registroRow("03/11/2026", "Costas", "Row", load: 40),
            registroRow("10/11/2026", "Costas", "Row", kind: SetKind.warmup, load: 100),
            registroRow("10/11/2026", "Costas", "Row", load: 40),
        ])
        XCTAssertEqual(l.best(l.sets(exercise: "Row", day: "2026-11-10")) ?? 0, 53.3, accuracy: 0.001)
        XCTAssertEqual(l.volume(routine: "Costas", day: "2026-11-10"), 400)
    }

    func testVolumeConvertsPoundsToKilograms() {
        let l = makeLedger(
            registro: [
                registroRow("03/11/2026", "Braços", "Curl", load: 100, reps: 10),
                registroRow("03/11/2026", "Braços", "Rosca", load: 40, reps: 10),
            ],
            exercises: [[.text("Curl"), .empty, .empty, .text("lb")], [.text("Rosca"), .empty, .empty, .text("kg")]]
        )
        XCTAssertEqual(l.unit(of: "Curl"), .lb)
        XCTAssertEqual(l.volume(routine: "Braços", day: "2026-11-03"), 1000 * WeightUnit.poundInKg + 400, accuracy: 0.001)
    }

    func testPlatesAreReadAndCountInTheVolumeAtAnEstimate() {
        XCTAssertEqual(WeightUnit.parse("placas"), .plates)
        XCTAssertEqual(WeightUnit.parse(" Placa "), .plates)
        XCTAssertEqual(WeightUnit.parse("LB"), .lb)
        XCTAssertEqual(WeightUnit.parse(""), .kg)
        XCTAssertEqual(WeightUnit.plates.rawValue, "placas", "what the Unidade column stores")

        let l = makeLedger(
            registro: [
                registroRow("21/11/2026", "Pernas", "Leg Press", load: 100, reps: 10),
                registroRow("21/11/2026", "Pernas", "Calf (stack)", load: 7, reps: 15),
            ],
            exercises: [[.text("Leg Press"), .empty, .empty, .text("kg")], [.text("Calf (stack)"), .empty, .empty, .text("placas")]]
        )
        XCTAssertEqual(l.unit(of: "Calf (stack)"), .plates)
        XCTAssertEqual(l.volume(routine: "Pernas", day: "2026-11-21"), 1000 + 7 * 15 * 4.5, accuracy: 0.001,
                       "each plate counts as about 4.5 kg")
        XCTAssertEqual(l.best(l.sets(exercise: "Calf (stack)", day: "2026-11-21")) ?? 0, 10.5, accuracy: 0.001,
                       "the 1RM is still estimated, in plates (Epley above 10 reps: 7 × 1.5)")
    }

    func testTemplateFromPlanWhenRoutineWasNeverDone() {
        let l = makeLedger(registro: [], plan: [
            planRow("Costas", order: 2, "B", sets: 2, reps: "12"),
            planRow("Costas", order: 1, "A", sets: 4, reps: "15-12-10-6", rest: 120),
        ])
        let t = l.template(routine: "Costas", day: "2026-11-10")
        XCTAssertEqual(t.rows.map(\.exercise), ["A", "A", "A", "A", "B", "B"])
        XCTAssertEqual(t.rows.map(\.reps), [15, 12, 10, 6, 12, 12])
        XCTAssertEqual(l.restTarget(exercise: "A", routine: "Costas"), 120)
        XCTAssertEqual(l.restTarget(exercise: "B", routine: "Costas"), 90)
    }

    func testTemplateCopiesTheLastSessionOfUnconfiguredExercises() {
        let l = makeLedger(
            registro: [
                registroRow("03/11/2026", "Costas", "A", load: 40, reps: 12),
                registroRow("03/11/2026", "Costas", "A", kind: SetKind.drop, load: 40, reps: 8),
                registroRow("03/11/2026", "Costas", "A", load: 30, reps: 6),
                registroRow("03/11/2026", "Costas", "B", load: nil, reps: 10),
            ],
            plan: [
                planRow("Costas", order: 1, "A", sets: 4, reps: "15-12-10-6"),
                planRow("Costas", order: 2, "B", sets: 2, reps: "12"),
            ]
        )
        let t = l.template(routine: "Costas", day: "2026-11-10")
        XCTAssertEqual(t.rows.map(\.exercise), ["A", "A", "A", "B", "B"],
                       "A copies its logged sets from last time; B was never logged, so it uses Séries and Reps")
        XCTAssertEqual(t.rows.map(\.kind), ["", SetKind.drop, "", "", ""])
        XCTAssertEqual(t.rows.map(\.reps), [12, 8, 6, 12, 12])
        XCTAssertEqual(l.plannedExercises(t, day: "2026-11-10").map(\.sets), [2, 2], "a drop part is not a new set")
    }

    func testPreviewShowsEverySetWithTheSameSeriesLastTime() {
        let l = makeLedger(
            registro: [
                registroRow("03/11/2026", "Costas", "A", kind: SetKind.warmup, load: 20, reps: 15),
                registroRow("03/11/2026", "Costas", "A", kind: SetKind.drop, load: 40, reps: 8),
                registroRow("03/11/2026", "Costas", "A", load: 30, reps: 6),
            ],
            plan: [
                planRow("Costas", order: 1, "A", reps: "15-10-8-6", kinds: "Aquecimento, Normal, Drop, Normal"),
                planRow("Costas", order: 2, "B", reps: "12-12"),
            ]
        )
        let items = l.plannedExercises(l.template(routine: "Costas", day: "2026-11-10"), day: "2026-11-10")
        XCTAssertEqual(items.map(\.exercise), ["A", "B"], "in workout order: the first one is the first to do")

        let a = items[0]
        XCTAssertEqual(a.sets, 3)
        XCTAssertFalse(a.firstTime)
        XCTAssertEqual(a.rows.map(\.serie), ["1", "2", "3", "3.1"], "numbered as the sheet will number them")
        XCTAssertEqual(a.rows.map(\.kind), [SetKind.warmup, SetKind.normal, SetKind.drop, SetKind.normal])
        XCTAssertEqual(a.rows.map(\.reps), [15, 10, 8, 6])
        XCTAssertEqual(a.rows.map { $0.last?.load }, [20, 40, nil, nil],
                       "last time had series 1, 2 and 2.1: series 3 and 3.1 have nothing to show")
        XCTAssertEqual(a.rows.map { $0.last?.reps }, [15, 8, nil, nil])

        let b = items[1]
        XCTAssertTrue(b.firstTime)
        XCTAssertEqual(b.rows.map(\.serie), ["1", "2"])
        XCTAssertTrue(b.rows.allSatisfy { $0.last == nil })
    }

    func testPreviewOnlyLooksBeforeTheDay() {
        let l = makeLedger(
            registro: [
                registroRow("03/11/2026", "Costas", "A", load: 30, reps: 10),
                registroRow("10/11/2026", "Costas", "A", load: 35, reps: 10),
            ],
            plan: [planRow("Costas", order: 1, "A", reps: "10")]
        )
        let t = l.template(routine: "Costas", day: "2026-11-10")
        XCTAssertEqual(l.plannedExercises(t, day: "2026-11-10")[0].rows[0].last?.load, 30)
        XCTAssertEqual(l.plannedExercises(t, day: "2026-11-17")[0].rows[0].last?.load, 35)
    }

    func testTheLastSetOfTodaysWorkoutLeadsToFinalizarWithoutRest() {
        let today = "2026-11-28"
        let pending = makeLedger(registro: [
            registroRow("28/11/2026", "Pernas", "Squat", load: 60),
            registroRow("28/11/2026", "Pernas", "Calf", load: nil),
        ])
        XCTAssertEqual(pending.afterSet(routine: "Pernas", day: today, today: today), .rest)

        let done = makeLedger(registro: [
            registroRow("28/11/2026", "Pernas", "Squat", load: 60),
            registroRow("28/11/2026", "Pernas", "Calf", load: 30),
            registroRow("28/11/2026", "Peito", "Press", load: nil),
        ])
        XCTAssertEqual(done.afterSet(routine: "Pernas", day: today, today: today), .finish,
                       "another workout on the same day doesn't count")
        XCTAssertEqual(done.afterSet(routine: "Pernas", day: today, today: "2026-11-29"), .nothing,
                       "editing another day's workout opens nothing")

        let finalized = makeLedger(registro: [
            registroRow("28/11/2026", "Pernas", "Squat", load: 60, durationMinutes: 50),
            registroRow("28/11/2026", "Pernas", "Calf", load: 30),
        ])
        XCTAssertEqual(finalized.afterSet(routine: "Pernas", day: today, today: today), .nothing, "already finalized")
    }

    func testOnlyTodaysUnfinishedWorkoutIsInProgress() {
        let l = makeLedger(registro: [
            registroRow("09/11/2026", "Peito", "Supino", load: 40),
            registroRow("12/11/2026", "Ombro", "Press", load: 40, durationMinutes: 55),
            registroRow("16/11/2026", "Costas", "Row", load: 40),
            registroRow("16/11/2026", "Costas", "Row", load: nil),
        ])
        let byDay = Dictionary(uniqueKeysWithValues: l.sessions().map { ($0.day, $0) })
        let today = "2026-11-16"
        XCTAssertEqual(byDay[today].map { l.isInProgress($0, today: today) }, true)
        XCTAssertEqual(byDay["2026-11-12"].map { l.isInProgress($0, today: "2026-11-12") }, false, "finalized")
        XCTAssertEqual(byDay["2026-11-09"].map { l.isInProgress($0, today: today) }, false,
                       "an old session never finalized keeps its comparison")
    }

    func testSessionsAndStats() {
        let l = makeLedger(registro: [
            registroRow("03/11/2026", "Costas", "Row", load: 40, restSeconds: 90, durationMinutes: 50),
            registroRow("03/11/2026", "Costas", "Row", load: 40, restSeconds: 110),
            registroRow("10/11/2026", "Costas", "Row", load: 50),
            registroRow("10/11/2026", "Costas", "Row", load: nil),
        ])
        let sessions = l.sessions()
        XCTAssertEqual(sessions.map(\.day), ["2026-11-10", "2026-11-03"])
        let old = l.stats(sessions[1])
        XCTAssertEqual(old.duration, 50)
        XCTAssertEqual(old.averageRest ?? 0, 100, accuracy: 0.001)
        let recent = l.stats(sessions[0])
        XCTAssertEqual(recent.doneSeries, 1)
        XCTAssertEqual(recent.pending, 1)
        XCTAssertEqual(recent.volume, 500)
        XCTAssertEqual(recent.volumeChange ?? 0, 500.0 / 800 - 1, accuracy: 0.0001)
    }
}
