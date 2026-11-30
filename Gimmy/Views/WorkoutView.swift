import SwiftUI

/// Workout screen: progress, the open exercise with its quick-entry card, the other exercises compact.
struct WorkoutView: View {
    @Environment(AppModel.self) private var model
    @State private var restEditing: SetRow?
    @State private var restText = ""
    @State private var removing: SetRow?

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.workoutPath) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: Spacing.lg) {
                        WorkoutControls()
                        content
                    }
                    .padding(.horizontal, Spacing.md)
                    .padding(.top, Spacing.xs)
                    .padding(.bottom, Spacing.xl)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.focusedGroup?.id) { _, id in
                    guard let id else { return }
                    withAnimation(.smooth) { proxy.scrollTo("g\(id)", anchor: .top) }
                }
            }
            .background(Color.appBackground)
            .navigationTitle(model.routine ?? "Treino")
            .toolbarBackground(Color.appBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { MoreMenu() }
            }
            .dismissKeyboardToolbar()
            .refreshable { await model.reload() }
            .navigationDestination(for: String.self) { key in
                SessionDetailView(key: key, allowsEditing: false)
            }
            .safeAreaInset(edge: .bottom) { RestTimerBar() }
        }
        .sheet(item: Binding(
            get: { model.entry },
            set: { if $0 == nil { model.dismissEditor() } else { model.entry = $0 } }
        ), onDismiss: { model.editorClosed() }) { _ in SetEditorSheet() }
        .sheet(isPresented: $model.addingExercise) { AddExerciseSheet() }
        .sheet(isPresented: $model.finishing) { FinishSheet() }
        .alert("Descanso depois desta série", isPresented: Binding(
            get: { restEditing != nil },
            set: { if !$0 { restEditing = nil } }
        )) {
            TextField("ex.: 130 para 1:30", text: $restText)
                .keyboardType(.numberPad)
            Button("Salvar") {
                if let row = restEditing { saveRest(row) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Deixe vazio para apagar.")
        }
        .confirmationDialog(removingBlock ? "Remover este bloco?" : "Remover esta série?", isPresented: Binding(
            get: { removing != nil },
            set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { row in
            Button(removingBlock ? "Remover bloco" : "Remover série", role: .destructive) {
                Task {
                    if let error = await model.remove(model.draft(for: row)) { model.show(error, error: true) }
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text(removingBlock
                 ? "A série e as partes dela saem do treino e da planilha, e as seguintes deste exercício são renumeradas. Para só apagar as cargas e manter o bloco, use Limpar bloco."
                 : "A série sai do treino e da planilha, e as seguintes deste exercício são renumeradas. Para só apagar a carga e manter a série no lugar, use Limpar série.")
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.availableRoutines.isEmpty {
            NoticeCard(
                title: "Nenhum treino vigente",
                message: "Nenhum treino vale em \(Fmt.fullDay(model.day)). Crie um ou ajuste a vigência na aba Configurar.",
                systemImage: "list.bullet.clipboard",
                actionTitle: "Configurar treinos"
            ) {
                model.tab = .setup
            }
        } else if model.currentRows.isEmpty {
            StartCard()
        } else {
            session
        }
    }

    @ViewBuilder
    private var session: some View {
        let rows = model.currentRows
        let groups = model.ledger.groups(rows)
        let focused = model.focusedGroup

        SessionClockRow()
        ProgressHeader(rows: rows)

        if let minutes = rows.first?.duration, let first = rows.first, let day = first.day {
            NavigationLink(value: "\(day)|\(first.routine)") {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.statusSuccess)
                    Text("Treino finalizado · \(Fmt.minutes(minutes))")
                        .font(AppFont.bodyBold)
                        .foregroundStyle(Color.textPrimary)
                    Spacer()
                    Text("Ver resumo").font(AppFont.caption).foregroundStyle(Color.textSecondary)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.textMuted)
                }
                .appCard(padding: 14, radius: Radius.lg)
            }
            .buttonStyle(.plain)
        }

        ForEach(groups, id: \.id) { group in
            if group.id == focused?.id {
                ExerciseCard(
                    group: group,
                    onEditRest: { row in
                        restText = row.rest.map { Fmt.duration(Double($0)) } ?? ""
                        restEditing = row
                    },
                    onRemove: { removing = $0 }
                )
                .id("g\(group.id)")
            } else {
                CompactExerciseCard(group: group)
                    .id("g\(group.id)")
            }
        }

        Button {
            model.addingExercise = true
        } label: {
            Label("Adicionar exercício", systemImage: "plus")
        }
        .buttonStyle(SecondaryButtonStyle(height: 44))
        .disabled(model.busy != nil)

        if rows.contains(where: \.isDone) {
            let finished = rows.first?.duration != nil
            Button {
                model.finishing = true
            } label: {
                Label(finished ? "Editar resumo do treino" : "Finalizar sessão de treino", systemImage: "flag.fill")
            }
            .buttonStyle(SecondaryButtonStyle(height: 48, foreground: .textSecondary, background: .appSurfaceLow))
            .disabled(model.busy != nil)
        }
    }

    /// The series being removed has drop or rest-pause parts.
    private var removingBlock: Bool {
        removing.map { model.ledger.block(of: $0).count > 1 } ?? false
    }

    private func saveRest(_ row: SetRow) {
        var draft = model.draft(for: row)
        draft.rest = restText
        Task {
            if let error = await model.save(draft, clear: false) { model.show(error, error: true) }
        }
    }
}

// MARK: - Header

/// Routine and date pickers.
private struct WorkoutControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Menu {
                Picker("Treino", selection: Binding(
                    get: { model.routine ?? "" },
                    set: { model.selectRoutine($0) }
                )) {
                    let trained = model.routinesOnDay
                    ForEach(model.availableRoutines, id: \.self) { name in
                        if trained.contains(name) {
                            Label(name, systemImage: "checkmark.circle.fill").tag(name)
                        } else {
                            Text(name).tag(name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet").font(.system(size: 12, weight: .semibold))
                    Text("Trocar treino")
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.textPrimary)
                .padding(.horizontal, Spacing.sm)
                .frame(height: 36)
                .background(Color.appSurfaceHigh, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(Color.appBorderDefault, lineWidth: 1))
            }
            .disabled(model.busy != nil || model.availableRoutines.isEmpty)

            Spacer()

            DatePicker(
                "Data",
                selection: Binding(
                    get: { DayKey.date(model.day) ?? Date() },
                    set: { model.selectDay(DayKey.from($0)) }
                ),
                displayedComponents: .date
            )
            .labelsHidden()
            .environment(\.locale, Locale(identifier: "pt_BR"))
        }
    }
}

/// "X de Y séries concluídas" and volume, over a thin progress bar.
private struct ProgressHeader: View {
    @Environment(AppModel.self) private var model
    let rows: [SetRow]

    var body: some View {
        let series = rows.filter { !$0.serie.contains(".") }
        let doneSeries = series.filter(\.isDone).count
        let fraction = rows.isEmpty ? 0 : Double(rows.filter(\.isDone).count) / Double(rows.count)
        let volume = model.ledger.volume(rows)

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.busy ?? "\(doneSeries) de \(series.count) séries concluídas")
                    .foregroundStyle(model.busy == nil ? Color.textSecondary : Color.linearBlue)
                Spacer()
                Text("\(Fmt.n0(volume)) kg levantados")
                    .foregroundStyle(Color.textSecondary)
            }
            .font(AppFont.caption)
            .monospacedDigit()

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.appSurfaceHigh)
                    Capsule()
                        .fill(Color.linearBlue)
                        .frame(width: proxy.size.width * fraction)
                }
            }
            .frame(height: 4)
            .animation(.smooth, value: fraction)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Total workout time, ticking while today's workout is open.
private struct SessionClockRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.sessionClock {
        case .hidden:
            EmptyView()
        case .notStarted:
            HStack {
                ClockChip(title: "Iniciar cronômetro do treino", systemImage: "stopwatch") { model.startClock() }
                Spacer()
            }
        case .running(let since, let counted):
            TimelineView(.periodic(from: since, by: 1)) { context in
                ClockLine(elapsed: SessionClock.elapsed(since: since, counted: counted, now: context.date), paused: false) {
                    model.pauseClock()
                }
            }
        case .paused(let elapsed):
            ClockLine(elapsed: elapsed, paused: true) { model.resumeClock() }
        }
    }
}

/// Elapsed time, its label, and the Pausar / Continuar button. Paused, the time stays put in gray.
private struct ClockLine: View {
    let elapsed: TimeInterval
    let paused: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Image(systemName: paused ? "pause.circle" : "stopwatch")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(paused ? Color.textMuted : Color.linearBlue)
                Text(Fmt.clock(elapsed))
                    .font(AppFont.number(28))
                    .foregroundStyle(paused ? Color.textSecondary : Color.textPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(paused ? "Pausado" : "Tempo de treino").captionLabel()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(paused ? "Tempo de treino, pausado" : "Tempo de treino")
            .accessibilityValue(Fmt.clock(elapsed))

            Spacer(minLength: Spacing.xs)

            ClockChip(title: paused ? "Continuar" : "Pausar", systemImage: paused ? "play.fill" : "pause.fill", action: toggle)
                .accessibilityLabel(paused ? "Continuar o cronômetro do treino" : "Pausar o cronômetro do treino")
        }
    }
}

/// Small secondary button used by the workout clock.
private struct ClockChip: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.textPrimary)
                .padding(.horizontal, Spacing.sm)
                .frame(minHeight: 36)
                .background(Color.appSurfaceHigh, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(Color.appBorderDefault, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Exercise cards

/// The open exercise: every set, actions per set, add a set.
private struct ExerciseCard: View {
    @Environment(AppModel.self) private var model
    let group: ExerciseGroup
    let onEditRest: (SetRow) -> Void
    let onRemove: (SetRow) -> Void
    /// The row a dragged series is over.
    @State private var dropTarget: Int?

    var body: some View {
        let ledger = model.ledger
        // One line per series: a drop or rest-pause shows with its parts, and is logged and edited as a whole.
        let series = SeriesRows.split(group.rows)
        let canMove = model.busy == nil && model.entry == nil

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: Spacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Image(systemName: "dumbbell.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.linearBlue)
                        Text(group.exercise)
                            .font(AppFont.titleLarge)
                            .foregroundStyle(Color.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button {
                        withAnimation(.smooth) { model.collapseAll() }
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.textSecondary)
                            .frame(width: 28, height: 28)
                            .background(Color.appSurfaceHigh, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                            .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Recolher \(group.exercise)")
                }
                Text(lastTime(ledger))
                    .font(AppFont.caption)
                    .foregroundStyle(Color.textSecondary)
                    .monospacedDigit()
                if let notes = planNotes(ledger) {
                    Label(notes, systemImage: "info.circle")
                        .font(AppFont.caption)
                        .foregroundStyle(Color.textSecondary)
                        .labelStyle(NoteLabelStyle())
                }
                ExerciseChips(status: ledger.status(group, day: model.day), record: ledger.isRecord(group, day: model.day))
            }

            Divider().overlay(Color.appBorder)

            VStack(spacing: 0) {
                ForEach(Array(series.enumerated()), id: \.element.id) { index, _ in
                    SeriesLine(
                        group: group,
                        series: series,
                        index: index,
                        canMove: canMove,
                        dropTarget: $dropTarget,
                        onEditRest: onEditRest,
                        onRemove: onRemove
                    )
                    if index < series.count - 1 {
                        Divider().overlay(Color.appBorder.opacity(0.4))
                    }
                }
            }

            Button {
                Task { await model.addSet(to: group) }
            } label: {
                Label("Adicionar série", systemImage: "plus")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(model.busy != nil)
        }
        .appCard()
    }

    /// The exercise's notes from the routine configuration.
    private func planNotes(_ ledger: Ledger) -> String? {
        guard let routine = model.routine,
              let notes = ledger.planItem(exercise: group.exercise, routine: routine, day: model.day)?.notes,
              !notes.isEmpty else { return nil }
        return notes
    }

    private func lastTime(_ ledger: Ledger) -> String {
        guard let previous = ledger.previousDay(exercise: group.exercise, before: model.day) else {
            return "Primeira vez neste exercício"
        }
        let sets = ledger.sets(exercise: group.exercise, day: previous).filter { !$0.isWarmup }
        return "Última: \(Fmt.shortDay(previous)) · " + sets.map { Fmt.set($0.load, $0.reps) }.joined(separator: "  ·  ")
    }
}

/// One series of the open exercise: a set alone, or a drop or rest-pause with its parts in one line.
/// Tap to log or edit it, hold for its menu, drag it onto another series to take its place.
private struct SeriesLine: View {
    @Environment(AppModel.self) private var model
    let group: ExerciseGroup
    let series: [SeriesRows]
    let index: Int
    let canMove: Bool
    @Binding var dropTarget: Int?
    let onEditRest: (SetRow) -> Void
    let onRemove: (SetRow) -> Void

    var body: some View {
        let item = series[index]
        if let main = item.main {
            let row = main.row
            content(item, main: main, selected: model.entry?.row.row == row || dropTarget == row
                    || item.rows.contains { $0.row == model.highlightedRow })
                .id(row)
                .contextMenu {
                    SetActions(series: item, onEditRest: onEditRest, onRemove: onRemove)
                }
                // Hold and drag a series (with its drops or rest-pause parts) onto another to take its place.
                .modifier(SeriesDragSource(row: row, title: "Série \(main.serie.isEmpty ? "•" : main.serie)", enabled: canMove))
                .dropDestination(for: String.self) { items, _ in
                    dropTarget = nil
                    guard canMove, let source = items.first.flatMap(SeriesOrder.row(fromPayload:)),
                          group.rows.contains(where: { $0.row == source }) else { return false }
                    Task { await model.moveSeries(in: group, fromRow: source, toRow: row) }
                    return true
                } isTargeted: { over in
                    if over { dropTarget = row } else if dropTarget == row { dropTarget = nil }
                }
                .accessibilityActions {
                    if canMove && index > 0 {
                        Button("Subir série") {
                            Task { await model.moveSeries(in: group, fromRow: row, toRow: series[index - 1].id) }
                        }
                    }
                    if canMove && index < series.count - 1 {
                        Button("Descer série") {
                            Task { await model.moveSeries(in: group, fromRow: row, toRow: series[index + 1].id) }
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private func content(_ item: SeriesRows, main: SetRow, selected: Bool) -> some View {
        let ledger = model.ledger
        let preset = model.preset(for: main)
        if item.rows.count == 1 {
            SetRowView(set: WorkoutSet(row: main, ledger: ledger, preset: preset), isSelected: selected) {
                model.select(main)
            }
        } else {
            SeriesRowView(
                series: item,
                // A logged series shows what is saved; its unsaved edit only shows as a mark.
                summary: ledger.seriesSummary(item, preset: item.isDone ? nil : preset),
                note: ledger.seriesNote(item),
                delta: main.isDone ? ledger.delta(main, ledger.lastSet(for: main)) : nil,
                isPreset: preset != nil,
                isSelected: selected
            ) {
                model.select(main)
            }
        }
    }
}

/// Lets a series be held and dragged; the preview names it.
private struct SeriesDragSource: ViewModifier {
    let row: Int
    let title: String
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.draggable(SeriesOrder.dragPayload(row: row)) {
                Label(title, systemImage: "line.3.horizontal")
                    .font(AppFont.bodyBold)
                    .foregroundStyle(Color.textPrimary)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xs)
                    .background(Color.appSurfaceHighest, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
        } else {
            content
        }
    }
}

/// Other exercises in the workout, one line each. Tap to open.
private struct CompactExerciseCard: View {
    @Environment(AppModel.self) private var model
    let group: ExerciseGroup

    var body: some View {
        let done = group.rows.filter(\.isDone).count
        let total = group.rows.filter { !$0.serie.contains(".") }.count
        let status = model.ledger.status(group, day: model.day)
        let complete = done == group.rows.count

        Button {
            withAnimation(.smooth) { model.focus(group) }
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: complete ? "checkmark" : done > 0 ? "circle.lefthalf.filled" : "circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(complete ? Color.statusSuccess : Color.textMuted)
                    .frame(width: 28, height: 28)
                    .background(Color.appSurfaceHigh, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(group.exercise)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(1)
                    Text(subtitle(done: done, total: total, complete: complete, status: status))
                        .font(AppFont.caption)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.textMuted)
            }
            .appCard(padding: 14, radius: Radius.lg)
        }
        .buttonStyle(.plain)
        .disabled(model.busy != nil)
    }

    private func subtitle(done: Int, total: Int, complete: Bool, status: ExerciseStatus?) -> String {
        let count = "\(total) \(total == 1 ? "série" : "séries")"
        if complete { return status.map { "\(count) · \($0.text)" } ?? count }
        if done > 0 { return "\(done) de \(group.rows.count) registradas" }
        return "\(count) planejadas"
    }
}

// MARK: - Set actions

/// Type, going to failure, repeat last, rest, clear and remove for one series, in its long-press menu.
/// A drop or rest-pause acts as a whole: its parts are cleared or removed with it.
private struct SetActions: View {
    @Environment(AppModel.self) private var model
    let series: SeriesRows
    let onEditRest: (SetRow) -> Void
    let onRemove: (SetRow) -> Void

    var body: some View {
        if let main = series.main, let tail = series.rows.last {
            let last = model.ledger.lastSet(for: main)
            let open = model.entry?.row.row == main.row ? model.entry : nil
            let style = open?.style ?? series.style
            let isBlock = series.rows.count > 1 || style.chains

            Section("Série \(main.serie.isEmpty ? "•" : main.serie)") {
                Picker(selection: Binding(
                    get: { style.technique },
                    set: { type in
                        model.select(main)
                        model.chooseTechnique(type)
                    }
                )) {
                    ForEach(SeriesStyle.techniques) { type in
                        Text(type.title).tag(type)
                    }
                } label: {
                    Label("Tipo", systemImage: "tag")
                }
                .pickerStyle(.menu)

                if style.allowsFailure {
                    Toggle(isOn: Binding(
                        get: { style.toFailure },
                        set: { on in
                            model.select(main)
                            model.entry?.toFailure = on
                        }
                    )) {
                        Label(style.chains ? "Última parte até a falha" : "Até a falha", systemImage: "flame")
                    }
                }

                if let last {
                    Button {
                        model.select(main)
                        model.entry?.load = Fmt.loadInput(last.load)
                        model.entry?.reps = String(last.reps ?? 0)
                    } label: {
                        Label("Repetir a última: \(Fmt.set(last.load, last.reps))", systemImage: "arrow.uturn.backward")
                    }
                }

                if series.isDone {
                    Button {
                        onEditRest(tail)
                    } label: {
                        Label(isBlock ? "Descanso depois do bloco…" : "Descanso…", systemImage: "timer")
                    }
                }
            }

            Section {
                if model.preset(for: main) != nil {
                    Button {
                        model.discardUnsaved(main)
                    } label: {
                        Label("Desfazer alterações não salvas", systemImage: "arrow.uturn.backward")
                    }
                }
                if series.rows.contains(where: \.isDone) {
                    Button(role: .destructive) {
                        Task {
                            if let error = await model.save(model.draft(for: main), clear: true) { model.show(error, error: true) }
                        }
                    } label: {
                        Label(isBlock ? "Limpar bloco" : "Limpar série", systemImage: "eraser")
                    }
                }
                Button(role: .destructive) {
                    onRemove(main)
                } label: {
                    Label(isBlock ? "Remover bloco" : "Remover série", systemImage: "trash")
                }
            }
        }
    }
}

// MARK: - Start and notices

/// Before the workout exists in the sheet: the button that creates it, and every set it will get.
private struct StartCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let routine = model.routine {
            let template = model.ledger.template(routine: routine, day: model.day)
            if template.rows.isEmpty {
                let version = model.ledger.version(named: routine, on: model.day)
                NoticeCard(
                    title: "Treino sem exercícios",
                    message: "Adicione os exercícios e as séries de \(routine) na aba Configurar.",
                    systemImage: "list.bullet.rectangle",
                    actionTitle: "Configurar \(routine)"
                ) {
                    model.tab = .setup
                    model.setupPath = version.map { [PlanRoute.routine($0.id)] } ?? []
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(Fmt.weekday(model.day)), \(Fmt.shortDay(model.day))")
                            .captionLabel()
                        Text("Cópia do treino configurado: exercícios, tipos de série e reps. As cargas você preenche na hora.")
                            .font(AppFont.body)
                            .foregroundStyle(Color.textSecondary)
                    }

                    // Above the list, which can run long: starting never needs a scroll.
                    Button {
                        Task { await model.startSession() }
                    } label: {
                        HStack(spacing: 8) {
                            if model.busy != nil { ProgressView().tint(.white) }
                            Text(model.busy ?? "Começar treino")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.busy != nil)

                    VStack(spacing: 0) {
                        let items = model.ledger.plannedExercises(template, day: model.day)
                        ForEach(items) { item in
                            PlannedExerciseView(item: item)
                                .padding(.vertical, Spacing.sm)
                            if item.id != items.last?.id {
                                Divider().overlay(Color.appBorder.opacity(0.4))
                            }
                        }
                    }
                }
                .appCard()
            }
        }
    }
}

/// One exercise of the start card: name and set count, then each set with its type, target reps and last time.
private struct PlannedExerciseView: View {
    let item: PlannedExercise

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.exercise)
                    .font(AppFont.bodyBold)
                    .foregroundStyle(Color.textPrimary)
                Spacer(minLength: Spacing.xs)
                Text("\(item.sets) \(item.sets == 1 ? "série" : "séries")")
                    .font(AppFont.number(13, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
            }
            ForEach(item.rows) { set in
                let type = SetType(kind: set.kind)
                HStack(spacing: 14) {
                    SetBadge(label: set.serie, type: type, filled: false)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(set.reps) reps")
                            .font(AppFont.number(15, weight: .semibold))
                            .foregroundStyle(Color.textPrimary)
                            .monospacedDigit()
                        Text("\(type.rawValue) · \(note(set))")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(type.tintColor.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Série \(set.serie), \(type.title), \(set.reps) reps, \(note(set))")
            }
        }
    }

    private func note(_ set: PreviewSet) -> String {
        if let last = set.last { return "última \(Fmt.set(last.load, last.reps))" }
        return item.firstTime ? "1ª vez" : "sem essa série na última vez"
    }
}

struct NoticeCard: View {
    let title: String
    let message: String
    let systemImage: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 28))
                .foregroundStyle(Color.textMuted)
            Text(title)
                .font(AppFont.titleMedium)
                .foregroundStyle(Color.textPrimary)
            Text(message)
                .font(AppFont.body)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(SecondaryButtonStyle(height: 44))
                    .padding(.top, Spacing.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .appCard(padding: Spacing.xl)
    }
}

/// Icon and text aligned on the first line, for notes that wrap.
private struct NoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.font(.system(size: 11, weight: .semibold))
            configuration.title
        }
    }
}

private struct MoreMenu: View {
    @Environment(AppModel.self) private var model
    @State private var showingAbout = false

    var body: some View {
        Group {
            if model.busy != nil {
                ProgressView()
            } else {
                menu
            }
        }
        .sheet(isPresented: $showingAbout) { AboutView() }
    }

    private var menu: some View {
        Menu {
            Button("Recarregar da planilha", systemImage: "arrow.clockwise") {
                Task { await model.reload() }
            }
            if let url = model.config.spreadsheetURL {
                Link(destination: url) {
                    Label("Abrir a planilha", systemImage: "tablecells")
                }
            }
            Button("Sobre o app", systemImage: "info.circle") {
                showingAbout = true
            }
            Divider()
            Button("Sair da conta Google", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                model.signOut()
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Mais opções")
    }
}
