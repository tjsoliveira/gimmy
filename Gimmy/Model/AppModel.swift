import Foundation
import Observation
import UIKit

struct Banner: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

struct RestState: Codable, Equatable {
    var row: Int
    var exercise: String
    var day: String
    var start: Date
    var target: Int
    var alerted: Bool
}

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable { case needsConfig, signedOut, loading, ready, failed(String) }
    enum Tab: Hashable { case workout, history, setup }

    var phase: Phase = .loading
    var ledger = Ledger()
    var day = DayKey.from(Date())
    var routine: String?
    var busy: String?
    var banner: Banner?
    var signInError: String?
    var tab: Tab = .workout
    var workoutPath: [String] = []
    var historyPath: [String] = []
    var setupPath: [PlanRoute] = []
    /// The set open in the editor sheet.
    var entry: SetDraft?
    var entryError: String?
    /// Editor contents closed without saving, per set.
    var drafts = DraftStore()
    /// Any row of the exercise shown open on the workout screen.
    var focusedRow: Int?
    /// The user collapsed the open exercise: all show closed until one is opened again.
    var allCollapsed = false
    var addingExercise = false
    var finishing = false
    /// The workout's last set was saved from the set editor: Finalizar opens once the editor has closed.
    var finishAfterEditor = false
    /// A type that would take the parts out of the open drop or rest-pause, waiting for the user to confirm.
    var confirmTechnique: SetType?
    /// A finished workout that differs from its routine: the app asks to make a new routine from it.
    var newRoutineOffer: NewRoutineOffer?
    var rest: RestState?
    var highlightedRow: Int?

    let config: AppConfig
    private let auth: GoogleAuth
    /// Internal (not private) for the routine setup in AppModel+Plan.swift.
    let sheets: SheetsClient
    let defaults = UserDefaults.standard
    @ObservationIgnored var tabIDs: [String: Int] = [:]

    init() {
        let config = AppConfig.load()
        let auth = GoogleAuth(config: config)
        self.config = config
        self.auth = auth
        self.sheets = SheetsClient(spreadsheetID: config.spreadsheetID, auth: auth)
    }

    // MARK: - Derived state

    var currentRows: [SetRow] {
        guard let routine else { return [] }
        return ledger.sessionRows(day: day, routine: routine)
    }

    var currentSession: Session? {
        guard let routine else { return nil }
        return ledger.sessions().first { $0.day == day && $0.routine == routine }
    }

    /// Routines that already have sets on the selected day.
    var routinesOnDay: Set<String> {
        Set(ledger.rows.filter { $0.day == day && $0.reps != nil }.map(\.routine))
    }

    /// What the routine picker offers on the selected day: the routines in force, plus any already logged that day.
    var availableRoutines: [String] {
        let valid = ledger.routines(on: day)
        var seen = Set(valid)
        let logged = ledger.rows.filter { $0.day == day && $0.reps != nil && !$0.routine.isEmpty }.map(\.routine)
        return valid + logged.filter { seen.insert($0).inserted }
    }

    // MARK: - Lifecycle

    func start() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") { loadDemo(); return }
        #endif
        guard config.isComplete else { phase = .needsConfig; return }
        guard auth.hasSession else { phase = .signedOut; return }
        await initialLoad()
    }

    func signIn() async {
        signInError = nil
        do {
            try await auth.signIn()
            await initialLoad()
        } catch AuthError.cancelled {
            return
        } catch {
            signInError = error.localizedDescription
        }
    }

    func signOut() {
        auth.signOut()
        dismissRest()
        entry = nil
        focusedRow = nil
        allCollapsed = false
        ledger = Ledger()
        workoutPath = []
        historyPath = []
        setupPath = []
        phase = .signedOut
    }

    func initialLoad() async {
        phase = .loading
        do {
            try await loadAll()
            pickRoutine()
            phase = .ready
            restoreRest()
            ensureSelection()
        } catch {
            if isAuthError(error) {
                signInError = error.localizedDescription
                phase = .signedOut
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    #if DEBUG
    /// Sample data for the README screenshots: no Google account, nothing is written.
    private func loadDemo() {
        let tabs = DemoData.make()
        var next = Ledger()
        next.parsePlan(tabs.plan)
        next.parseExercises(tabs.exercises)
        next.parseRegistro(tabs.registro)
        ledger = next
        day = DayKey.from(Date())
        routine = "Costas"
        phase = .ready
        if let row = tabs.restRow, let x = ledger.row(row) {
            rest = RestState(row: x.row, exercise: x.exercise, day: x.day ?? day, start: Date().addingTimeInterval(-47),
                             target: ledger.restTarget(exercise: x.exercise, routine: x.routine, day: day), alerted: false)
        }
        setClock(SessionClock.Record(since: Date().addingTimeInterval(-38 * 60)), day: day, routine: "Costas")
    }
    #endif

    func reload() async {
        if let message = await perform("Recarregando…", write: false, {
            try await self.loadAll()
            self.pickRoutine()
            self.ensureSelection()
        }) {
            show(message, error: true)
        }
    }

    private func loadAll() async throws {
        let plan = try await sheets.values("Rotinas!A1:L")
        async let exercises = sheets.values("'Exercícios'!A1:D")
        async let registro = sheets.values("Registro!A1:Q")
        let (e, r) = try await (exercises, registro)
        var next = Ledger()
        next.parsePlan(plan)
        next.parseExercises(e)
        next.parseRegistro(r)
        ledger = next
    }

    private func loadRegistro() async throws {
        ledger.parseRegistro(try await sheets.values("Registro!A1:Q"))
    }

    func loadPlan() async throws {
        ledger.parsePlan(try await sheets.values("Rotinas!A1:L"))
    }

    // MARK: - Selection

    func selectRoutine(_ value: String) {
        routine = value
        defaults.set(value, forKey: "treino")
        entry = nil
        focusedRow = nil
        allCollapsed = false
        ensureSelection()
    }

    func selectDay(_ value: String) {
        day = value
        if phase == .ready { pickRoutine() }
        entry = nil
        focusedRow = nil
        allCollapsed = false
        ensureSelection()
    }

    /// The routine logged on the day, else the current choice if still offered, else the last used, else the first.
    func pickRoutine() {
        if let today = ledger.rows.first(where: { $0.day == day && $0.reps != nil && !$0.routine.isEmpty }) {
            routine = today.routine
            return
        }
        let available = availableRoutines
        if let routine, available.contains(routine) { return }
        let saved = defaults.string(forKey: "treino")
        routine = saved.flatMap { available.contains($0) ? $0 : nil } ?? available.first
    }

    func openForEditing(_ session: Session) {
        day = session.day
        routine = session.routine
        workoutPath = []
        tab = .workout
        entry = nil
        focusedRow = nil
        allCollapsed = false
        ensureSelection()
    }

    // MARK: - Focus & quick entry

    /// The exercise shown open; nil once every set is logged (see `Focus`).
    var focusedGroup: ExerciseGroup? {
        Focus.group(ledger.groups(currentRows), focusedRow: focusedRow, collapsed: allCollapsed)
    }

    func focus(_ group: ExerciseGroup) {
        guard busy == nil else { return }
        focusedRow = group.rows.first?.row
        allCollapsed = false
    }

    /// Closes the open exercise; none opens again until the user taps one.
    func collapseAll() {
        focusedRow = nil
        allCollapsed = true
    }

    /// Keeps the open exercise and the edited set valid after data changes.
    func ensureSelection() {
        let rows = currentRows
        guard !rows.isEmpty else { entry = nil; focusedRow = nil; return }
        if let e = entry, !rows.contains(where: { $0.row == e.row.row && $0.exercise == e.row.exercise }) { entry = nil }
        if let f = focusedRow, !rows.contains(where: { $0.row == f }) { focusedRow = nil }
    }

    /// Once an exercise has no sets left to log, opens the next one that has, or closes it when it was the last.
    private func advanceFocus(after row: Int) {
        let rows = currentRows
        focusedRow = Focus.after(row, rows: rows, groups: ledger.groups(rows), current: focusedRow)
    }

    // MARK: - Workout

    func startSession() async {
        guard let routine else { return }
        var alreadyThere = false
        let error = await perform("Montando o treino…", write: true) {
            try await self.loadRegistro()
            if !self.currentRows.isEmpty { alreadyThere = true; return }
            let t = self.ledger.template(routine: routine, day: self.day)
            guard !t.rows.isEmpty else { return }
            let start = self.ledger.registroRowCount + 1
            var values: [[OutCell]] = []
            for (i, x) in t.rows.enumerated() {
                let firstOfExercise = i == 0 || t.rows[i - 1].exercise != x.exercise
                values.append([
                    i == 0 ? .number(Double(DayKey.serial(self.day))) : .blank,
                    i == 0 ? .text(routine) : .blank,
                    firstOfExercise ? .text(x.exercise) : .blank,
                    .text(x.kind),
                    .blank,
                    .number(Double(x.reps)),
                ])
            }
            try await self.sheets.update("Registro!A\(start):F\(start + values.count - 1)", values)
            try await self.loadRegistro()
            self.defaults.set(routine, forKey: "treino")
            self.setClock(SessionClock.Record(since: Date()), day: self.day, routine: routine)
        }
        if let error { show(error, error: true); return }
        ensureSelection()
        show(alreadyThere ? "Esse treino já estava na planilha." : "Treino montado. Registre a primeira série.")
    }

    func select(_ x: SetRow) {
        guard busy == nil else { return }
        setEntry(x)
    }

    /// Opens the editor on the series of `x`: tapping a part opens the whole series on that part.
    private func setEntry(_ x: SetRow) {
        let fresh = draft(for: x)
        if var kept = drafts.draft(for: fresh.row) {
            kept.row = fresh.row
            kept.last = fresh.last
            kept.openPart = fresh.openPart
            entry = kept
        } else {
            entry = fresh
        }
        entryError = nil
        focusedRow = x.row
        allCollapsed = false
    }

    /// The user closed the editor without saving: keep what they filled in for next time.
    func dismissEditor() {
        if let e = entry {
            if e.differs(from: draft(for: e.row)) { drafts.stash(e) } else { drafts.remove(e.row.row) }
        }
        entry = nil
        entryError = nil
    }

    /// What was typed for this series and not saved, if any: "pré-definida" in the list, or
    /// "alteração não salva" on a logged one. `x` is any row of it.
    func preset(for x: SetRow) -> SetDraft? {
        drafts.unsaved(draft(for: x))
    }

    /// The open editor holds something not saved yet.
    var entryChanged: Bool {
        guard let e = entry else { return false }
        return e.differs(from: draft(for: e.row))
    }

    /// Puts the open editor back to what the sheet holds, dropping what was typed and not saved.
    func undoEntry() {
        guard let e = entry else { return }
        drafts.remove(e.row.row)
        entry = draft(for: e.row)
        entryError = nil
        confirmTechnique = nil
    }

    /// Drops what was typed and not saved for the series of `x`, from the list's long-press menu.
    func discardUnsaved(_ x: SetRow) {
        let main = draft(for: x).row
        drafts.remove(main.row)
        show("Alterações desfeitas.")
    }

    /// What the editor opens with for the series of `x` (the set and its parts); see `Ledger.blockDraft`.
    func draft(for x: SetRow) -> SetDraft {
        ledger.blockDraft(for: x, day: day)
    }

    /// The pause offered between the parts of a drop or rest-pause: the last one recorded for the exercise,
    /// else 10 s for a drop and 15 s for a rest-pause.
    func chainPause(kind: String, for x: SetRow) -> String {
        Fmt.duration(Double(ledger.chainPause(kind: kind, exercise: x.exercise, before: x.day ?? day)))
    }

    /// Sets the open series' technique. Leaving a drop or rest-pause that has parts asks first (`confirmTechnique`).
    func chooseTechnique(_ type: SetType, confirmed: Bool = false) {
        guard var e = entry else { return }
        if !confirmed && e.undoesBlock(type) {
            confirmTechnique = type
            return
        }
        confirmTechnique = nil
        e.setTechnique(type, pause: chainPause(kind: SeriesStyle(technique: type).technique.sheetValue, for: e.row))
        entry = e
    }

    /// Saves the series as a whole: the set and its drop or rest-pause parts, adding or taking out part rows so
    /// the sheet matches the editor. `clear` empties its loads instead. Returns an error to show, or nil once saved.
    func save(_ d: SetDraft, clear: Bool) async -> String? {
        if clear { return await clearSeries(d) }
        let block = ledger.block(of: d.row)
        guard let x = block.first else { return nil }
        let style = d.style
        let drop = style.technique == .dropset
        guard let load = Parse.number(d.load), load >= 0 else {
            return "Informe a carga em \(d.unit.rawValue) (use 0 para peso do corpo)."
        }
        guard let reps = Int(d.reps.trimmingCharacters(in: .whitespaces)), reps > 0 else { return "Informe quantas reps você fez." }
        var sets: [(load: Double, reps: Int)] = [(load, reps)]
        if style.chains {
            guard !d.minis.isEmpty else {
                return drop ? "Adicione pelo menos um drop, ou troque o tipo da série." : "Adicione pelo menos uma mini-série, ou troque o tipo da série."
            }
            for m in d.minis {
                guard let l = Parse.number(m.load), l >= 0, let r = Int(m.reps.trimmingCharacters(in: .whitespaces)), r > 0 else {
                    return drop ? "Confira carga e reps dos drops." : "Confira carga e reps das mini-séries do rest-pause."
                }
                sets.append((l, r))
            }
        }
        // The rest after the series is edited once it was logged, and goes on its last row.
        let wasDone = block.allSatisfy(\.isDone)
        var restProvided = false
        var newRest: Int?
        if wasDone {
            switch RestInput.parse(d.rest) {
            case .invalid:
                return "Descanso: use minutos e segundos, por exemplo 1:30."
            case .empty:
                restProvided = true
            case .seconds(let s):
                if s > 3600 { return "Descanso: use minutos e segundos, por exemplo 1:30." }
                restProvided = true
                newRest = s
            }
        }
        // The pause goes on the set and on every part but the last.
        var pause: Int?
        if style.chains {
            switch RestInput.parse(d.pause) {
            case .empty: pause = nil
            case .seconds(let s) where s > 0 && s <= 600: pause = s
            default: return drop ? "Pausa entre os drops: use segundos, por exemplo 10." : "Pausa entre as mini-séries: use segundos, por exemplo 10."
            }
        }
        let kinds = style.kinds(parts: style.chains ? sets.count - 1 : 0)
        let restChanged = restProvided && newRest != block.last?.rest
        // When parts come or go, the last row changes: the rest after the series moves to the new one.
        let writesRest = restProvided && (restChanged || kinds.count != block.count)
        let plan = BlockSave.plan(first: x.row, existing: block.count, style: style, sets: sets,
                                  pause: pause, rest: newRest, writesRest: writesRest)
        RestAlerts.requestPermission()

        // A sheet can't open while another is closing: from the editor, Finalizar waits for it (`editorClosed`).
        let editorOpen = entry != nil
        var finishNow = false
        var conflict = false
        var message = ""
        let error = await perform("Salvando…", write: true) {
            guard try await self.verify(block) else {
                try await self.loadRegistro()
                conflict = true
                return
            }
            if plan.insertCount > 0 {
                try await self.sheets.insertRows(sheetID: AppConfig.registroSheetID, after: plan.insertAfter, count: plan.insertCount)
                self.shiftRest(after: plan.insertAfter, by: plan.insertCount)
                self.drafts.shift(after: plan.insertAfter, by: plan.insertCount)
            }
            if !plan.deleteRows.isEmpty {
                try await self.sheets.deleteRows(sheetID: AppConfig.registroSheetID, rows: plan.deleteRows)
                for row in plan.deleteRows.sorted(by: >) { self.rowDeleted(row) }
            }
            var ranges: [(range: String, rows: [[OutCell]])] = [("Registro!D\(plan.first):F\(plan.last)", plan.cells)]
            for (row, cell) in plan.restCells.sorted(by: { $0.key < $1.key }) {
                ranges.append(("Registro!P\(row)", [[cell]]))
            }
            try await self.sheets.update(ranges)

            let unitChanged = d.unit != self.ledger.unit(of: x.exercise)
            if unitChanged { try await self.setUnit(x.exercise, d.unit) }

            if plan.changesRows {
                try await self.loadRegistro()
            } else {
                for i in kinds.indices {
                    self.mutate(plan.first + i) { y in
                        y.kind = kinds[i]
                        y.load = sets[i].load
                        y.reps = sets[i].reps
                        if i < kinds.count - 1, let pause { y.rest = pause }
                        if i == kinds.count - 1, writesRest { y.rest = newRest; y.pendingRest = nil }
                    }
                }
                self.ledger.renumber()
            }
            self.drafts.remove(x.row)
            if self.entry?.row.row == x.row { self.entry = nil }

            guard let saved = self.ledger.row(x.row) else { return }
            let tail = self.ledger.row(plan.last) ?? saved
            var pieces = [self.ledgerPartsLabel(kinds.count - 1, drop: drop)]
            if let pause, kinds.count > 1 { pieces.append("pausa de \(Fmt.duration(Double(pause))) entre \(drop ? "eles" : "elas")") }
            if style.toFailure { pieces.append("até a falha") }
            if let delta = self.ledger.change(for: saved) {
                pieces.append(delta.isNew ? "série nova, +\(Fmt.n1(delta.value)) no 1RM"
                              : delta.isUp ? "+\(Fmt.n1(delta.value)) no 1RM" : delta.isDown ? "−\(Fmt.n1(-delta.value)) no 1RM" : "igual à última")
            }
            if restChanged { pieces.append(newRest.map { "descanso \(Fmt.duration(Double($0)))" } ?? "descanso apagado") }
            if unitChanged { pieces.append("\(x.exercise) agora em \(d.unit.rawValue)") }
            message = pieces.joined(separator: " · ") + "."

            // Logging a series (or changing its parts) starts the rest after it, or ends the workout.
            if !wasDone || plan.changesRows {
                let day = saved.day ?? self.day
                switch self.ledger.afterSet(routine: saved.routine, day: day, today: DayKey.from(Date())) {
                case .rest:
                    self.startRest(after: tail)
                case .finish:
                    self.dismissRest()
                    if editorOpen { self.finishAfterEditor = true } else { finishNow = true }
                case .nothing:
                    self.dismissRest()
                }
                let clock = self.clockRecord(day: day, routine: saved.routine)
                let next = SessionClock.Record.afterSetLogged(clock, now: Date())
                if next != clock { self.setClock(next, day: day, routine: saved.routine) }
            }
        }
        if conflict {
            entry = nil
            ensureSelection()
            show("A planilha mudou desde que você abriu o app. Confira a série e salve de novo.", error: true)
            return nil
        }
        if let error { return error }
        advanceFocus(after: plan.last)
        show(message)
        if finishNow { finishing = true }
        return nil
    }

    /// Empties the loads of the whole series (the set and its parts); types and reps stay.
    private func clearSeries(_ d: SetDraft) async -> String? {
        let block = ledger.block(of: d.row)
        guard let first = block.first?.row, let last = block.last?.row else { return nil }
        var conflict = false
        let error = await perform("Limpando…", write: true) {
            guard try await self.verify(block) else {
                try await self.loadRegistro()
                conflict = true
                return
            }
            try await self.sheets.update("Registro!E\(first):E\(last)", block.map { _ in [OutCell.blank] })
            for x in block { self.mutate(x.row) { $0.load = nil } }
            self.drafts.remove(first)
            if self.entry?.row.row == first { self.entry = nil }
            if let rest = self.rest, (first...last).contains(rest.row) { self.dismissRest() }
        }
        if conflict {
            entry = nil
            ensureSelection()
            show("A planilha mudou desde que você abriu o app. Confira a série e tente de novo.", error: true)
            return nil
        }
        if let error { return error }
        show(block.count > 1 ? "Bloco limpo: as cargas saíram, tipos e reps continuam." : "Série limpa.")
        return nil
    }

    /// Row `row` was deleted: the drafts and the rest clock below it move up.
    private func rowDeleted(_ row: Int) {
        drafts.removeAndShift(row)
        guard let rest else { return }
        if rest.row == row {
            dismissRest()
        } else if rest.row > row {
            self.rest?.row -= 1
            saveRest()
        }
    }

    /// The set editor finished closing.
    func editorClosed() {
        guard finishAfterEditor else { return }
        finishAfterEditor = false
        finishing = true
    }

    /// Moves the series holding row `fromRow` to the place of the series holding `toRow`, in the same exercise.
    /// The other series keep their order, and the routine's configuration follows; see `SeriesOrder`.
    func moveSeries(in group: ExerciseGroup, fromRow: Int, toRow: Int) async {
        guard entry == nil else { return }
        let rows = group.rows
        guard let from = SeriesOrder.block(of: fromRow, in: rows), let to = SeriesOrder.block(of: toRow, in: rows),
              from != to else { return }
        guard let order = SeriesOrder.move(rows, series: from, to: to),
              let first = rows.first?.row, let last = rows.last?.row else {
            show("Não dá para mover: uma série que termina em drop ou rest-pause sem a parte seguinte precisa ficar por último.", error: true)
            return
        }
        let day = rows.first?.day ?? self.day
        let item = rows.first.flatMap { ledger.planItem(exercise: group.exercise, routine: $0.routine, day: day) }
        let follow = SeriesOrder.planFollow(plan: item.map { ledger.plannedSets($0, before: day) },
                                            workoutSeries: SeriesOrder.blocks(rows).count, from: from, to: to)
        var conflict = false
        var moves: [Int: Int] = [:]
        var planWritten = false
        let error = await perform("Reordenando…", write: true) {
            let fresh = try await self.sheets.values("Registro!D\(first):P\(last)")
            func line(_ i: Int) -> [Cell] { i < fresh.count ? fresh[i] : [] }
            guard rows.count == last - first + 1,
                  rows.enumerated().allSatisfy({ i, x in RegistroRow.matches(line(i), x) }) else {
                try await self.loadRegistro()
                conflict = true
                return
            }
            var dToG: [[OutCell]] = []
            var rest: [[OutCell]] = []
            for (position, source) in order.enumerated() {
                let content = RegistroRow.content(line(source))
                dToG.append(content.dToG)
                rest.append([content.rest])
                if source != position { moves[rows[source].row] = rows[position].row }
            }
            try await self.sheets.update([
                ("Registro!D\(first):G\(last)", dToG),
                ("Registro!P\(first):P\(last)", rest),
            ])
            self.drafts.remap(moves)
            if let state = self.rest, let moved = moves[state.row] {
                self.rest?.row = moved
                self.saveRest()
            }
            try await self.loadRegistro()
            // The workout is saved; the configuration following it is a second step that may fail on its own.
            if case .reorder(let sets) = follow, let item {
                planWritten = (try? await self.writePlannedOrder(item, sets)) ?? false
            }
        }
        if conflict {
            show("A planilha mudou desde que você abriu o app. Confira e arraste de novo.", error: true)
            return
        }
        if let error { show(error, error: true); return }
        UISelectionFeedbackGenerator().selectionChanged()
        switch follow {
        case .reorder:
            show(planWritten
                 ? "Série movida. A configuração de \(group.exercise) também mudou: o próximo treino sai nessa ordem."
                 : "Série movida no treino de hoje, mas não consegui mudar a configuração de \(group.exercise). Ajuste a ordem em Configurar.",
                 error: !planWritten)
        case .followsLastWorkout:
            show("Série movida. O próximo treino copia este, então sai nessa ordem.")
        case .notInRoutine:
            show("Série movida. \(group.exercise) não está na configuração do treino, então a ordem vale só para hoje.")
        case .differs:
            show("Série movida só no treino de hoje: ele tem séries diferentes da configuração de \(group.exercise). Para as próximas semanas, mude a ordem em Configurar.")
        }
    }

    private func ledgerPartsLabel(_ count: Int, drop: Bool) -> String {
        if count == 0 { return "Série salva" }
        if drop { return "Série e \(count) \(count == 1 ? "drop salvos" : "drops salvos")" }
        return "Rest-pause salvo com \(count) \(count == 1 ? "mini-série" : "mini-séries")"
    }

    func addSet(to group: ExerciseGroup) async {
        guard let last = group.rows.last else { return }
        var conflict = false
        let error = await perform("Adicionando série…", write: true) {
            guard try await self.verify(last) else {
                try await self.loadRegistro()
                conflict = true
                return
            }
            try await self.sheets.insertRows(sheetID: AppConfig.registroSheetID, after: last.row, count: 1)
            self.shiftRest(after: last.row, by: 1)
            self.drafts.shift(after: last.row, by: 1)
            try await self.sheets.update("Registro!A\(last.row + 1):F\(last.row + 1)", [[.blank, .blank, .blank, .blank, .blank, .number(Double(last.reps ?? 10))]])
            try await self.loadRegistro()
        }
        if conflict { show("A planilha mudou. Confira e toque em Adicionar série de novo.", error: true); return }
        if let error { show(error, error: true); return }
        if let next = ledger.row(last.row + 1) { select(next) }
    }

    /// Returns an error to show in the sheet, or nil once it can close.
    func addExercise(name raw: String, sets: Int, reps: Int, unit: WeightUnit) async -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Escolha ou escreva o exercício." }
        guard (1...12).contains(sets) else { return "Use de 1 a 12 séries." }
        guard reps > 0 else { return "Informe as reps." }
        guard let last = currentRows.last else { return nil }
        var conflict = false
        let error = await perform("Adicionando…", write: true) {
            guard try await self.verify(last) else {
                try await self.loadRegistro()
                conflict = true
                return
            }
            try await self.sheets.insertRows(sheetID: AppConfig.registroSheetID, after: last.row, count: sets)
            self.shiftRest(after: last.row, by: sets)
            self.drafts.shift(after: last.row, by: sets)
            let values: [[OutCell]] = (0..<sets).map { i in
                [.blank, .blank, i == 0 ? .text(name) : .blank, .blank, .blank, .number(Double(reps))]
            }
            try await self.sheets.update("Registro!A\(last.row + 1):F\(last.row + sets)", values)
            if !self.ledger.exercises.contains(name) || unit != self.ledger.unit(of: name) {
                try await self.setUnit(name, unit)
            }
            try await self.loadRegistro()
        }
        if conflict {
            addingExercise = false
            show("A planilha mudou. Confira e tente de novo.", error: true)
            return nil
        }
        if let error { return error }
        addingExercise = false
        if let first = ledger.row(last.row + 1) {
            focusedRow = first.row
            allCollapsed = false
        }
        show("\(name) adicionado com \(sets) \(sets == 1 ? "série" : "séries").")
        return nil
    }

    /// Deletes the whole series: the set and its drop or rest-pause parts. Date, routine, exercise name and
    /// duration live on the first rows, so they move to the row after the series first.
    /// Returns an error to show in the editor, or nil once it can close.
    func remove(_ d: SetDraft) async -> String? {
        let block = ledger.block(of: d.row)
        guard let x = block.first, let first = block.first?.row, let last = block.last?.row else { return nil }
        var conflict = false
        let error = await perform("Removendo…", write: true) {
            guard try await self.verify(block) else {
                try await self.loadRegistro()
                conflict = true
                return
            }
            let raw = try await self.sheets.values("Registro!A\(first):Q\(last + 1)")
            func line(_ i: Int) -> [Cell] { i < raw.count ? raw[i] : [] }
            func filled(_ c: Cell) -> Bool { c != .empty }
            let current = line(0)
            let next = line(last - first + 1)

            let sameSession = filled(next.at(5)) && Parse.day(next.at(12)) == x.day && Parse.text(next.at(13)) == x.routine
            let sameExercise = sameSession && Parse.text(next.at(14)) == x.exercise
            if sameSession {
                let head: [OutCell] = [
                    filled(current.at(0)) && !filled(next.at(0)) ? .number(Double(DayKey.serial(x.day ?? self.day))) : .skip,
                    filled(current.at(1)) && !filled(next.at(1)) ? .text(Parse.text(current.at(1))) : .skip,
                    sameExercise && filled(current.at(2)) && !filled(next.at(2)) ? .text(Parse.text(current.at(2))) : .skip,
                ]
                if head.contains(where: { if case .skip = $0 { return false } else { return true } }) {
                    try await self.sheets.update("Registro!A\(last + 1):C\(last + 1)", [head])
                }
                if let minutes = Parse.minutes(current.at(16)), !filled(next.at(16)) {
                    try await self.sheets.update("Registro!Q\(last + 1)", [[.number(Double(minutes) / 1440)]])
                }
            }
            try await self.sheets.deleteRows(sheetID: AppConfig.registroSheetID, rows: Array(first...last))
            for row in (first...last).reversed() { self.rowDeleted(row) }
            if self.entry?.row.row == first { self.entry = nil }
            try await self.loadRegistro()
            self.ensureSelection()
        }
        if conflict {
            entry = nil
            ensureSelection()
            show("A planilha mudou desde que você abriu o app. Confira e tente de novo.", error: true)
            return nil
        }
        if let error { return error }
        show(block.count > 1 ? "Bloco removido, com as partes dele." : "Série removida.")
        return nil
    }

    func setUnit(_ exercise: String, _ unit: WeightUnit) async throws {
        if let row = ledger.exerciseSheetRow[exercise] {
            try await sheets.update("'Exercícios'!D\(row)", [[.text(unit.rawValue)]])
        } else {
            let row = ledger.exerciseRowCount + 1
            try await sheets.update("'Exercícios'!A\(row):D\(row)", [[.text(exercise), .blank, .blank, .text(unit.rawValue)]])
            ledger.exercises.append(exercise)
            ledger.exerciseSheetRow[exercise] = row
            ledger.exerciseRowCount = row
        }
        ledger.units[exercise] = unit
    }

    // MARK: - Finish

    func suggestedDuration() -> Int? {
        guard let z = currentSession else { return nil }
        if let d = ledger.stats(z).duration { return d }
        guard let clock = clockRecord(day: z.day, routine: z.routine) else { return nil }
        let minutes = Int((clock.elapsed(now: Date()) / 60).rounded())
        return minutes > 0 && minutes < 300 ? minutes : nil
    }

    // MARK: - Session clock

    /// Bumped whenever a clock changes, so views reading it refresh.
    private var clockVersion = 0

    /// The workout's clock, kept on the phone. Older versions stored only the start time under "start:".
    func clockRecord(day: String, routine: String) -> SessionClock.Record? {
        _ = clockVersion
        if let data = defaults.data(forKey: clockKey(day, routine)),
           let record = try? JSONDecoder().decode(SessionClock.Record.self, from: data) {
            return record
        }
        let t = defaults.double(forKey: startKey(day, routine))
        return t > 0 ? SessionClock.Record(since: Date(timeIntervalSince1970: t)) : nil
    }

    private func setClock(_ record: SessionClock.Record?, day: String, routine: String) {
        defaults.removeObject(forKey: startKey(day, routine))
        if let record, let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: clockKey(day, routine))
        } else {
            defaults.removeObject(forKey: clockKey(day, routine))
        }
        clockVersion += 1
    }

    /// Total-time clock for the workout on screen.
    var sessionClock: SessionClock.State {
        guard let routine else { return .hidden }
        let rows = currentRows
        return SessionClock.state(
            record: clockRecord(day: day, routine: routine),
            hasSession: !rows.isEmpty,
            finished: rows.first?.duration != nil,
            isToday: day == DayKey.from(Date()),
            now: Date()
        )
    }

    /// Starts the clock now, for a workout whose start time is unknown.
    func startClock() {
        guard let routine else { return }
        setClock(SessionClock.Record(since: Date()), day: day, routine: routine)
    }

    /// Stops counting; the time so far is kept.
    func pauseClock() {
        guard let routine, let clock = clockRecord(day: day, routine: routine) else { return }
        setClock(clock.paused(now: Date()), day: day, routine: routine)
    }

    /// Counts again from the time kept at the pause.
    func resumeClock() {
        guard let routine, let clock = clockRecord(day: day, routine: routine) else { return }
        setClock(clock.resumed(now: Date()), day: day, routine: routine)
    }

    func finish(minutes raw: String) async -> String? {
        guard let z = currentSession, let first = z.rows.first else { return nil }
        guard let minutes = Int(raw.trimmingCharacters(in: .whitespaces)), minutes > 0, minutes < 600 else {
            return "Informe a duração do treino em minutos."
        }
        let offer = routineOffer(for: z)
        // Sets that did more reps than their targets raise them in the routine; targets never go down.
        let raised = ledger.raisedTargets(routine: z.routine, day: z.day)
        var written: [RaisedTargets] = []
        var conflict = false
        let error = await perform("Finalizando…", write: true) {
            guard try await self.verify(first) else {
                try await self.loadRegistro()
                conflict = true
                return
            }
            try await self.sheets.update("Registro!Q\(first.row)", [[.number(Double(minutes) / 1440)]])
            self.mutate(first.row) { $0.duration = minutes }
            // The workout is saved; the routine's targets are a second step that may fail on its own.
            written = (try? await self.writeRaisedTargets(raised)) ?? []
        }
        if conflict {
            finishing = false
            show("A planilha mudou. Confira e tente de novo.", error: true)
            return nil
        }
        if let error { return error }
        finishing = false
        dismissRest()
        setClock(nil, day: z.day, routine: z.routine)
        tab = .history
        historyPath = [z.key]
        if raised.isEmpty || written.count == raised.count {
            show(["Treino finalizado · \(Fmt.minutes(minutes)).", RaisedTargets.summary(written)].filter { !$0.isEmpty }.joined(separator: " "))
        } else {
            show("Treino finalizado · \(Fmt.minutes(minutes)). Não consegui gravar todas as metas novas na rotina; confira em Configurar.", error: true)
        }
        newRoutineOffer = offer
        Task { await resync() }
        return nil
    }

    /// Today's workout changed from its routine (and no newer version of it is already set): offer a new routine.
    private func routineOffer(for z: Session) -> NewRoutineOffer? {
        let today = DayKey.from(Date())
        guard z.day == today, let current = ledger.version(named: z.routine, on: z.day),
              !ledger.versions.contains(where: { $0.name == z.routine && ($0.start ?? "") > today }),
              NewRoutine.changed(session: z.rows, template: ledger.template(routine: z.routine, day: z.day))
        else { return nil }
        return NewRoutineOffer(session: z.key, routine: z.routine, version: current.id)
    }

    // MARK: - Rest timer

    private func startRest(after x: SetRow) {
        let target = SetKind.chainRest(x.kind) ?? ledger.restTarget(exercise: x.exercise, routine: x.routine, day: x.day ?? day)
        let state = RestState(row: x.row, exercise: x.exercise, day: x.day ?? day, start: Date(), target: target, alerted: false)
        rest = state
        saveRest()
        RestAlerts.schedule(after: target, exercise: x.exercise)
        watch(state)
    }

    private func watch(_ state: RestState) {
        let remaining = Double(state.target) - Date().timeIntervalSince(state.start)
        guard remaining > 0, !state.alerted else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard let self, var current = self.rest, current.start == state.start, !current.alerted else { return }
            current.alerted = true
            self.rest = current
            self.saveRest()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    /// Rows inserted above the set being rested move it down; keep the timer pointing at the same set.
    private func shiftRest(after row: Int, by count: Int) {
        guard let rest, rest.row > row else { return }
        self.rest?.row += count
        saveRest()
    }

    func dismissRest() {
        rest = nil
        defaults.removeObject(forKey: "rest")
        RestAlerts.cancel()
    }

    func recordRest() async {
        guard let state = rest, busy == nil else { return }
        let seconds = Int(Date().timeIntervalSince(state.start).rounded())
        dismissRest()
        guard let x = ledger.rows.first(where: { $0.row == state.row && $0.exercise == state.exercise && $0.day == state.day }) else {
            show("Não achei a série desse descanso (\(Fmt.duration(Double(seconds)))). Preencha no campo de descanso da série.", error: true)
            return
        }
        var ok = false
        var conflict = false
        _ = await perform("Registrando descanso…", write: true) {
            guard try await self.verify(x) else {
                try await self.loadRegistro()
                conflict = true
                return
            }
            try await self.sheets.update("Registro!P\(x.row)", [[.number(Double(seconds) / 86400)]])
            self.mutate(x.row) { $0.rest = seconds }
            ok = true
        }
        if ok {
            show("Descanso de \(Fmt.duration(Double(seconds))) registrado.")
            highlightNext(after: x)
            return
        }
        if conflict {
            show("A planilha mudou e o descanso não foi registrado.", error: true)
            return
        }
        // Keep the measured time on the set so it can be saved from the set's editor.
        if let i = ledger.rows.firstIndex(where: { $0.row == state.row && $0.exercise == state.exercise && $0.day == state.day }) {
            ledger.rows[i].pendingRest = seconds
            show("O descanso de \(Fmt.duration(Double(seconds))) não foi gravado. Toque na série para salvar de novo.", error: true)
        }
    }

    private func highlightNext(after x: SetRow) {
        let rows = currentRows
        guard let i = rows.firstIndex(where: { $0.row == x.row }) else { return }
        guard let next = rows[(i + 1)...].first(where: { !$0.isDone }) ?? rows.first(where: { !$0.isDone }) else { return }
        highlightedRow = next.row
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            if self?.highlightedRow == next.row { self?.highlightedRow = nil }
        }
    }

    private func saveRest() {
        guard let rest, let data = try? JSONEncoder().encode(rest) else { return }
        defaults.set(data, forKey: "rest")
    }

    private func restoreRest() {
        guard let data = defaults.data(forKey: "rest"),
              let state = try? JSONDecoder().decode(RestState.self, from: data),
              Date().timeIntervalSince(state.start) < 30 * 60,
              let x = ledger.rows.first(where: { $0.row == state.row && $0.exercise == state.exercise && $0.day == state.day }),
              x.isDone, x.rest == nil
        else {
            defaults.removeObject(forKey: "rest")
            return
        }
        rest = state
        watch(state)
    }

    // MARK: - Plumbing

    func show(_ text: String, error: Bool = false) {
        let banner = Banner(text: text, isError: error)
        self.banner = banner
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(error ? 6 : 3.2))
            if self?.banner == banner { self?.banner = nil }
        }
    }

    private func startKey(_ day: String, _ routine: String) -> String { "start:\(day)|\(routine)" }
    private func clockKey(_ day: String, _ routine: String) -> String { "clock:\(day)|\(routine)" }

    private func mutate(_ row: Int, _ change: (inout SetRow) -> Void) {
        if let i = ledger.rows.firstIndex(where: { $0.row == row }) { change(&ledger.rows[i]) }
    }

    /// Confirms the row still holds what we think it holds before writing to it.
    private func verify(_ x: SetRow) async throws -> Bool {
        let v = try await sheets.values("Registro!D\(x.row):O\(x.row)").first ?? []
        return RegistroRow.matches(v, x)
    }

    /// Whether consecutive rows (a series) still hold what the app shows, read in one request.
    private func verify(_ rows: [SetRow]) async throws -> Bool {
        guard let first = rows.first?.row, let last = rows.last?.row, last - first + 1 == rows.count else { return false }
        let v = try await sheets.values("Registro!D\(first):O\(last)")
        return rows.enumerated().allSatisfy { i, x in RegistroRow.matches(i < v.count ? v[i] : [], x) }
    }

    /// Runs one sheet operation at a time. Returns a message on failure.
    func perform(_ label: String, write: Bool, _ operation: () async throws -> Void) async -> String? {
        guard busy == nil else { return "Espere a operação em andamento terminar." }
        busy = label
        defer { busy = nil }
        do {
            try await operation()
            return nil
        } catch {
            if write, let e = error as? SheetsError, e.isUncertain {
                // The write may have reached the sheet: re-read it so the list shows what was saved.
                Task { await self.resync() }
            }
            return describe(error, write: write)
        }
    }

    /// Re-reads the Registro tab in the background, keeping the screen as is if it fails.
    private func resync() async {
        guard phase == .ready, let values = try? await sheets.values("Registro!A1:Q") else { return }
        ledger.parseRegistro(values)
        ensureSelection()
    }

    private func describe(_ error: Error, write: Bool) -> String {
        if isAuthError(error) {
            entry = nil
            addingExercise = false
            finishing = false
            signInError = "O acesso ao Google expirou. Entre de novo."
            phase = .signedOut
            return signInError ?? ""
        }
        if write, let e = error as? SheetsError, e.isUncertain {
            return "A conexão caiu e não sei se gravou. Estou relendo a planilha: confira se a série aparece como concluída antes de salvar de novo."
        }
        return error.localizedDescription
    }

    private func isAuthError(_ error: Error) -> Bool {
        if let e = error as? SheetsError { return e.kind == .auth }
        if let e = error as? AuthError {
            switch e {
            case .notSignedIn, .expired, .invalidGrant: return true
            default: return false
            }
        }
        return false
    }
}
