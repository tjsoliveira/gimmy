import SwiftUI

/// Opens when a set is tapped: the whole series in one panel, the set and its drop or rest-pause parts.
/// Nothing is written until Salvar (or Limpar / Remover), and then the series is written as a whole.
struct SetEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingRemoval = false
    /// The drop or rest-pause part the card's steppers edit; nil for the set itself.
    @State private var part: UUID?
    /// Guided logging: when the pause before the open part ends.
    @State private var pauseEnd: Date?

    var body: some View {
        NavigationStack {
            if let current = model.entry {
                // Writes only while the editor is open: a late write from a closing field must not reopen a saved set.
                let draft = Binding(get: { model.entry ?? current }, set: { if model.entry != nil { model.entry = $0 } })
                let block = model.ledger.block(of: current.row)
                let blockDone = block.allSatisfy(\.isDone)
                let isBlock = block.count > 1 || draft.wrappedValue.isChain
                let flow = primaryAction(draft.wrappedValue, blockDone: blockDone)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: Spacing.md) {
                            QuickEntryCardView(
                                draft: draft,
                                part: $part,
                                saveTitle: flow.title,
                                pauseEnd: pauseEnd,
                                onAddPart: { addPart(draft) },
                                onSave: flow.action,
                                secondaryTitle: flow.secondary,
                                onSecondary: save
                            )
                            .id("entry")
                            options(draft, block: block, blockDone: blockDone) { id in
                                part = id
                                withAnimation(.smooth) { proxy.scrollTo("entry", anchor: .top) }
                            }
                        }
                        .padding(Spacing.md)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .background(Color.appBackground)
                .navigationTitle(blockDone ? (isBlock ? "Editar bloco" : "Editar série") : (isBlock ? "Registrar bloco" : "Registrar série"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Color.appBackground, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancelar") { dismiss() }
                            .disabled(model.busy != nil)
                    }
                    // Anything typed and not saved can go back to what the sheet holds.
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Desfazer") {
                            part = nil
                            pauseEnd = nil
                            model.undoEntry()
                        }
                        .disabled(model.busy != nil || !model.entryChanged)
                        .accessibilityLabel("Desfazer alterações não salvas")
                    }
                }
                .dismissKeyboardToolbar()
                // The rest clock keeps running while a set is edited.
                .safeAreaInset(edge: .bottom) { RestTimerBar() }
                .confirmationDialog(isBlock ? "Remover este bloco?" : "Remover esta série?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                    Button(isBlock ? "Remover bloco" : "Remover série", role: .destructive) {
                        Task { model.entryError = await model.remove(current) }
                    }
                    Button("Cancelar", role: .cancel) {}
                } message: {
                    Text(isBlock
                         ? "A série e as partes dela saem do treino e da planilha, e as seguintes deste exercício são renumeradas. Para só apagar as cargas e manter o bloco, use Limpar bloco."
                         : "A série sai do treino e da planilha, e as seguintes deste exercício são renumeradas. Para só apagar a carga e manter a série no lugar, use Limpar série.")
                }
                .confirmationDialog("Desfazer o bloco?", isPresented: Binding(
                    get: { model.confirmTechnique != nil },
                    set: { if !$0 { model.confirmTechnique = nil } }
                ), titleVisibility: .visible) {
                    Button("Desfazer o bloco", role: .destructive) {
                        if let type = model.confirmTechnique {
                            part = nil
                            pauseEnd = nil
                            model.chooseTechnique(type, confirmed: true)
                        }
                    }
                    Button("Cancelar", role: .cancel) { model.confirmTechnique = nil }
                } message: {
                    Text(draft.wrappedValue.kind == SetKind.drop
                         ? "Os drops desta série saem do treino quando você salvar."
                         : "As mini-séries deste rest-pause saem do treino quando você salvar.")
                }
            }
        }
        .presentationDetents([.large])
        .presentationBackground(Color.appBackground)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.busy != nil)
        .preferredColorScheme(.dark)
        .onAppear {
            // Tapping a part opens the series on that part.
            if let e = model.entry, let i = e.openPart, e.minis.indices.contains(i) { part = e.minis[i].id }
        }
    }

    private func save() {
        guard let draft = model.entry else { return }
        Task { model.entryError = await model.save(draft, clear: false) }
    }

    /// The main button. While a drop or rest-pause is being logged for the first time, it goes part by part
    /// ("Feito · próxima: 3.1", with the pause counting), and saves the whole series at the last part.
    private func primaryAction(_ d: SetDraft, blockDone: Bool) -> (title: String, action: () -> Void, secondary: String?) {
        guard d.isChain && !d.minis.isEmpty else {
            return (d.row.isDone ? "Salvar alterações" : "Salvar série", save, nil)
        }
        if blockDone { return ("Salvar alterações", save, nil) }
        let current = part.flatMap { id in d.minis.firstIndex { $0.id == id } }
        let next = current.map { $0 + 1 } ?? 0
        guard next < d.minis.count else { return ("Salvar bloco", save, nil) }
        let label = ChainParts.label(serie: d.row.serie, part: next)
        return ("Feito · próxima: \(label)", { advance(to: next) }, "Salvar o bloco agora")
    }

    /// Guided logging: the open part is done, so the next one opens and the pause before it starts counting.
    private func advance(to next: Int) {
        guard let d = model.entry, d.minis.indices.contains(next) else { return }
        let current = part.flatMap { id in d.minis.firstIndex { $0.id == id } }
        let load = current.map { d.minis[$0].load } ?? d.load
        let reps = current.map { d.minis[$0].reps } ?? d.reps
        guard Parse.number(load) != nil, (Int(reps.trimmingCharacters(in: .whitespaces)) ?? 0) > 0 else {
            model.entryError = "Informe carga e reps da \(ChainParts.label(serie: d.row.serie, part: current)) antes de seguir."
            return
        }
        model.entryError = nil
        part = d.minis[next].id
        let seconds: Int
        if case .seconds(let s) = RestInput.parse(d.pause), s > 0 {
            seconds = s
        } else {
            seconds = ChainParts.defaultPause(d.kind)
        }
        pauseEnd = Date().addingTimeInterval(Double(seconds))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// `select` opens a drop or rest-pause part in the card above.
    @ViewBuilder
    private func options(_ draft: Binding<SetDraft>, block: [SetRow], blockDone: Bool, select: @escaping (UUID) -> Void) -> some View {
        let style = draft.wrappedValue.style
        let isBlock = block.count > 1 || style.chains

        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Tipo").captionLabel()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                ForEach(SeriesStyle.techniques) { type in
                    let on = style.technique == type
                    Button {
                        if !on { model.chooseTechnique(type) }
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(type.tintColor).frame(width: 6, height: 6)
                            Text(type.title)
                                .font(.system(size: 13, weight: on ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(on ? Color.textPrimary : Color.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(on ? Color.appSurfaceHighest : Color.appSurfaceHigh,
                                    in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .stroke(on ? type.tintColor.opacity(0.7) : Color.appBorderDefault, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }

            if style.allowsFailure {
                Toggle(isOn: draft.toFailure) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(style.chains ? "Última parte até a falha" : "Até a falha")
                            .font(AppFont.body)
                            .foregroundStyle(Color.textPrimary)
                        Text(style.chains
                             ? "A \(ChainParts.label(serie: draft.wrappedValue.row.serie, part: max(0, draft.wrappedValue.minis.count - 1))) fica marcada como Falha."
                             : "A série fica marcada como Falha.")
                            .font(AppFont.caption)
                            .foregroundStyle(Color.textSecondary)
                    }
                }
                .tint(Color.setFailure)
                .padding(.vertical, Spacing.xxs)
            }

            if style.chains {
                chainParts(draft, select: select)
            }

            if let last = draft.wrappedValue.last {
                Button {
                    draft.wrappedValue.load = Fmt.loadInput(last.load)
                    draft.wrappedValue.reps = String(last.reps ?? 0)
                } label: {
                    Label("Repetir a última: \(Fmt.n(last.load ?? 0)) \(draft.wrappedValue.unit.rawValue) × \(last.reps ?? 0)",
                          systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(SecondaryButtonStyle(height: 44))
                .padding(.top, Spacing.xxs)
            }

            if blockDone {
                Text(isBlock ? "Descanso depois do bloco (min:seg)" : "Descanso depois desta série (min:seg)").captionLabel()
                    .padding(.top, Spacing.xs)
                HStack(spacing: Spacing.xs) {
                    Button { bumpRest(draft, -15) } label: { Image(systemName: "minus") }
                        .buttonStyle(StepperButtonStyle())
                        .accessibilityLabel("Menos 15 segundos")
                    TextField("sem registro", text: draft.rest)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .font(AppFont.number(22))
                        .monospacedDigit()
                        .foregroundStyle(Color.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.appSurfaceLow, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .accessibilityLabel("Descanso")
                    Button { bumpRest(draft, 15) } label: { Image(systemName: "plus") }
                        .buttonStyle(StepperButtonStyle())
                        .accessibilityLabel("Mais 15 segundos")
                }
                Text("Digite só números: 130 vira 1:30, 45 vira 0:45.")
                    .font(AppFont.caption)
                    .foregroundStyle(Color.textMuted)
            }
        }
        .appCard()

        VStack(spacing: Spacing.xs) {
            if block.contains(where: \.isDone) {
                Button {
                    Task { model.entryError = await model.save(draft.wrappedValue, clear: true) }
                } label: {
                    Label(isBlock ? "Limpar bloco" : "Limpar série", systemImage: "eraser")
                }
                .buttonStyle(SecondaryButtonStyle(height: 44, foreground: .statusDanger, background: .appSurfaceLow))
                .disabled(model.busy != nil)
            }
            Button {
                confirmingRemoval = true
            } label: {
                Label(isBlock ? "Remover bloco" : "Remover série", systemImage: "trash")
            }
            .buttonStyle(SecondaryButtonStyle(height: 44, foreground: .statusDanger, background: .appSurfaceLow))
            .disabled(model.busy != nil)
        }
    }

    /// The drop or rest-pause parts after the set, saved with it. Each is edited in the card above;
    /// here they are listed to pick, add or take out, with the pause between them.
    @ViewBuilder
    private func chainParts(_ draft: Binding<SetDraft>, select: @escaping (UUID) -> Void) -> some View {
        let row = draft.wrappedValue.row
        let unit = draft.wrappedValue.unit.rawValue
        let drop = draft.wrappedValue.kind == SetKind.drop
        let tint = SetType(kind: draft.wrappedValue.kind).tintColor
        let minis = draft.wrappedValue.minis
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(drop ? "Drops" : "Mini-séries do rest-pause").captionLabel()
                .padding(.top, Spacing.xs)
            ForEach(Array(minis.enumerated()), id: \.element.id) { index, mini in
                let selected = part == mini.id
                let name = drop ? "Drop \(index + 1)" : "Mini-série \(index + 1)"
                HStack(spacing: Spacing.xs) {
                    Button {
                        select(mini.id)
                    } label: {
                        HStack(spacing: Spacing.sm) {
                            Text(ChainParts.label(serie: row.serie, part: index))
                                .font(AppFont.number(13))
                                .foregroundStyle(tint)
                                .frame(width: 34, alignment: .leading)
                            Text("\(mini.load.isEmpty ? "—" : mini.load) \(unit) × \(mini.reps.isEmpty ? "—" : mini.reps)")
                                .font(AppFont.number(17, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.textPrimary)
                            Spacer(minLength: Spacing.xs)
                            Text(selected ? "Editando" : "Editar")
                                .font(AppFont.caption)
                                .foregroundStyle(selected ? Color.textSecondary : Color.linearBlue)
                        }
                        .padding(.horizontal, Spacing.xs)
                        .frame(minHeight: 44)
                        .background(selected ? Color.linearBlueContainer : Color.appSurfaceLow,
                                    in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(name): \(mini.load) \(unit), \(mini.reps) reps")
                    .accessibilityHint("Abre nos controles de carga e reps do topo")

                    // A drop or rest-pause keeps at least one part; to have none, change the type.
                    if minis.count > 1 {
                        Button {
                            if part == mini.id { part = nil }
                            draft.wrappedValue.minis.removeAll { $0.id == mini.id }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.textMuted)
                                .frame(width: 36, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Tirar \(drop ? "o drop" : "a mini-série") \(index + 1)")
                    }
                }
            }
            Button {
                addPart(draft)
                if let id = draft.wrappedValue.minis.last?.id { select(id) }
            } label: {
                Label(drop ? "Adicionar drop" : "Adicionar mini-série", systemImage: "plus")
            }
            .buttonStyle(SecondaryButtonStyle(height: 40))
            HStack(spacing: Spacing.xs) {
                Text(drop ? "Pausa entre os drops" : "Pausa entre elas")
                    .font(AppFont.body)
                    .foregroundStyle(Color.textSecondary)
                Spacer(minLength: Spacing.xs)
                Button { bumpPause(draft, -5) } label: { Image(systemName: "minus") }
                    .buttonStyle(StepperButtonStyle())
                    .accessibilityLabel("Menos 5 segundos de pausa")
                TextField(Fmt.duration(Double(ChainParts.defaultPause(draft.wrappedValue.kind))), text: draft.pause)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(AppFont.number(20))
                    .monospacedDigit()
                    .foregroundStyle(Color.textPrimary)
                    .frame(width: 64, height: 44)
                    .background(Color.appSurfaceLow, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .accessibilityLabel(drop ? "Pausa entre os drops" : "Pausa entre as mini-séries")
                Button { bumpPause(draft, 5) } label: { Image(systemName: "plus") }
                    .buttonStyle(StepperButtonStyle())
                    .accessibilityLabel("Mais 5 segundos de pausa")
            }
            .padding(.top, Spacing.xxs)
            Text(drop
                 ? "Salvar grava o bloco inteiro: a série e os drops, com essa pausa depois de cada um; depois do último, o descanso é o do relógio. Registrando agora? Use Feito para ir de parte em parte com a pausa contando."
                 : "Salvar grava o bloco inteiro: a série e as mini-séries, com essa pausa depois de cada uma; depois da última, o descanso é o do relógio. Registrando agora? Use Feito para ir de parte em parte com a pausa contando.")
                .font(AppFont.caption)
                .foregroundStyle(Color.textMuted)
        }
    }

    /// A new part, opened in the card above: a drop takes about 20 % off the load, a rest-pause part repeats it.
    private func addPart(_ draft: Binding<SetDraft>) {
        let d = draft.wrappedValue
        if d.pause.isEmpty { draft.wrappedValue.pause = model.chainPause(kind: d.kind, for: d.row) }
        let mini = draft.wrappedValue.addPart()
        part = mini.id
    }

    private func bumpPause(_ draft: Binding<SetDraft>, _ delta: Int) {
        let current: Int
        if case .seconds(let s) = RestInput.parse(draft.wrappedValue.pause) {
            current = s
        } else {
            current = ChainParts.defaultPause(draft.wrappedValue.kind)
        }
        draft.wrappedValue.pause = Fmt.duration(Double(min(600, max(5, current + delta))))
    }

    private func bumpRest(_ draft: Binding<SetDraft>, _ delta: Int) {
        let next: Int
        if case .seconds(let current) = RestInput.parse(draft.wrappedValue.rest) {
            next = max(0, current + delta)
        } else {
            next = model.ledger.restTarget(exercise: draft.wrappedValue.row.exercise, routine: model.routine, day: model.day)
        }
        draft.wrappedValue.rest = Fmt.duration(Double(next))
    }
}
