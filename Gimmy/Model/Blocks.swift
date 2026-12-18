import Foundation

/// How a series is done: its technique and whether it goes to failure.
/// In the sheet, going to failure is the Falha type: on the set itself, or on the last part of a drop or
/// rest-pause. The parts before the last keep the technique's type, so the series continues (3.1, 3.2).
struct SeriesStyle: Equatable {
    /// Warm-up, normal, drop or rest-pause; never `.failure` (see `toFailure`).
    var technique: SetType
    var toFailure = false

    /// The types offered in the editors; Falha is the `toFailure` mark instead.
    static let techniques: [SetType] = [.warmup, .normal, .dropset, .restPause]

    init(technique: SetType, toFailure: Bool = false) {
        self.technique = technique == .failure ? .normal : technique
        self.toFailure = (toFailure || technique == .failure) && technique != .warmup
    }

    /// Reads a series from its column D types in order: the set, then its parts.
    init(kinds: [String]) {
        let first = SetType(kind: kinds.first ?? SetKind.normal)
        self.init(technique: first, toFailure: kinds.last == SetKind.failure)
    }

    /// Drop and rest-pause: the set has parts after it.
    var chains: Bool { technique == .dropset || technique == .restPause }

    /// Warm-ups don't go to failure.
    var allowsFailure: Bool { technique != .warmup }

    /// Column D for the set and `parts` parts after it (parts only count for a drop or rest-pause).
    /// A drop or rest-pause with no part keeps its type alone, and the next set would continue it,
    /// so the editors always give one at least one part.
    func kinds(parts: Int) -> [String] {
        guard chains else {
            return [toFailure ? SetKind.failure : technique.sheetValue]
        }
        guard parts > 0 else { return [technique.sheetValue] }
        return Array(repeating: technique.sheetValue, count: parts) + [toFailure ? SetKind.failure : SetKind.normal]
    }

    /// "Rest-pause", "Drop até a falha", "Até a falha".
    var title: String {
        guard toFailure else { return technique.title }
        return chains ? "\(technique.title) até a falha" : "Até a falha"
    }

    /// The type's part of a caption ("REST-PAUSE", "NORMAL"), in the type's color; the red "ATÉ A FALHA" notice
    /// follows when the series goes to failure. A single set to failure shows the notice alone.
    var captionType: String? { chains || !toFailure ? technique.rawValue : nil }

    /// How each set of one exercise (types in order) shows: the type of the series it belongs to, so the parts
    /// of a drop or rest-pause share its color; the failure mark only on the set marked Falha.
    static func perSet(_ kinds: [String]) -> [SeriesStyle] {
        var out: [SeriesStyle] = []
        for block in SeriesOrder.blocks(kinds: kinds) {
            let technique = SeriesStyle(kinds: block.map { kinds[$0] }).technique
            for i in block { out.append(SeriesStyle(technique: technique, toFailure: kinds[i] == SetKind.failure)) }
        }
        return out
    }
}

/// A series of a workout as the list shows it: the set and its drop or rest-pause parts.
struct SeriesRows: Identifiable, Equatable {
    var rows: [SetRow]
    var id: Int { rows.first?.row ?? 0 }
    var main: SetRow? { rows.first }
    var parts: [SetRow] { Array(rows.dropFirst()) }
    var style: SeriesStyle { SeriesStyle(kinds: rows.map(\.kind)) }
    var isDone: Bool { rows.allSatisfy(\.isDone) }

    /// An exercise's rows in sheet order, one entry per series.
    static func split(_ rows: [SetRow]) -> [SeriesRows] {
        SeriesOrder.blocks(rows).map { SeriesRows(rows: $0.map { rows[$0] }) }
    }
}

/// Text for a series in one line.
enum SeriesText {
    /// "40 kg × 8 + 6 + 4" when every part has the set's load (rest-pause), "40×8 → 30×6 kg" otherwise;
    /// a dash for what is still empty. Without `unit`, the short form for "última": "40×8+6+4", "40×8→30×6".
    static func summary(loads: [Double?], reps: [Int?], unit: String?) -> String {
        let repsText = reps.map { r in r.map { String($0) } ?? "—" }
        let first = loads.first ?? nil
        let sameLoad = loads.allSatisfy { $0 == first }
        if sameLoad {
            let load = first.map(Fmt.n) ?? "—"
            guard let unit else { return "\(load)×" + repsText.joined(separator: "+") }
            return "\(load) \(unit) × " + repsText.joined(separator: " + ")
        }
        let pairs = zip(loads, repsText).map { "\($0.map(Fmt.n) ?? "—")×\($1)" }
        guard let unit else { return pairs.joined(separator: "→") }
        return pairs.joined(separator: " → ") + " \(unit)"
    }
}

/// What a save writes to the sheet for a series as a whole: the set and its parts.
struct BlockSave: Equatable {
    /// Rows inserted right after `insertAfter` (the series' last row) for parts added.
    var insertAfter: Int
    var insertCount = 0
    /// The series' last rows, deleted for parts taken out.
    var deleteRows: [Int] = []
    /// First row of the series.
    var first: Int
    /// Columns D:F from `first`, one line per row of the saved series.
    var cells: [[OutCell]] = []
    /// Column P by row: the pause on the set and every part but the last, and the rest after the series.
    var restCells: [Int: OutCell] = [:]

    var last: Int { first + cells.count - 1 }
    var changesRows: Bool { insertCount > 0 || !deleteRows.isEmpty }

    /// `existing` is how many rows the series has now (from `first`); `sets` the set and then each part,
    /// as saved. Parts only count for a drop or rest-pause. `pause` goes on every row but the last;
    /// `rest`, when `writesRest`, on the last (nil clears it).
    static func plan(first: Int, existing: Int, style: SeriesStyle, sets: [(load: Double, reps: Int)],
                     pause: Int?, rest: Int?, writesRest: Bool) -> BlockSave {
        let parts = style.chains ? max(0, sets.count - 1) : 0
        let kinds = style.kinds(parts: parts)
        let lastExisting = first + max(1, existing) - 1
        var out = BlockSave(insertAfter: lastExisting, first: first)
        out.insertCount = max(0, kinds.count - existing)
        if kinds.count < existing { out.deleteRows = Array((first + kinds.count)...lastExisting) }
        out.cells = zip(kinds, sets).map { kind, entry -> [OutCell] in [.text(kind), .number(entry.load), .number(Double(entry.reps))] }
        if parts > 0, let pause {
            for row in first..<(first + parts) { out.restCells[row] = seconds(pause) }
        }
        if writesRest { out.restCells[out.last] = rest.map(seconds) ?? .blank }
        return out
    }

    private static func seconds(_ s: Int) -> OutCell { .number(Double(s) / 86400) }
}

/// A planned series in Configurar: its style and the reps of the set and of each part.
struct PlanSeries: Identifiable, Equatable {
    let id = UUID()
    var style: SeriesStyle
    /// The set's reps, then each part's; a single entry unless the technique chains.
    var reps: [Int]

    static func == (a: PlanSeries, b: PlanSeries) -> Bool { a.style == b.style && a.reps == b.reps }

    var parts: Int { max(0, reps.count - 1) }

    /// A routine's planned sets, one entry per series. A drop or rest-pause saved without a part gets one.
    static func group(_ sets: [PlanSet]) -> [PlanSeries] {
        SeriesOrder.blocks(kinds: sets.map(\.kind)).map { block in
            var series = PlanSeries(style: SeriesStyle(kinds: block.map { sets[$0].kind }), reps: block.map { sets[$0].reps })
            if !series.style.chains { series.reps = Array(series.reps.prefix(1)) }
            if series.style.chains && series.reps.count == 1 { series.addPart() }
            return series
        }
    }

    /// Back to the routine's planned sets (columns G and J).
    static func flatten(_ series: [PlanSeries]) -> [PlanSet] {
        series.flatMap { s in
            zip(s.style.kinds(parts: s.parts), s.reps).map { PlanSet(kind: $0, reps: $1) }
        }
    }

    /// Switches the technique: a drop or rest-pause gets a first part, any other type loses its parts.
    mutating func setTechnique(_ technique: SetType) {
        style = SeriesStyle(technique: technique, toFailure: style.toFailure)
        if style.chains {
            if reps.count == 1 { addPart() }
        } else {
            reps = Array(reps.prefix(1))
        }
    }

    /// A rest-pause part starts at about a third of the set's reps, then repeats the last part; a drop repeats the reps.
    mutating func addPart() {
        let base = reps.last ?? 10
        let next = style.technique == .restPause && reps.count == 1 ? ChainParts.suggestedReps(after: base) : base
        reps.append(max(1, next))
    }

    /// Takes out the last part; a drop or rest-pause keeps at least one.
    mutating func removePart() {
        guard reps.count > 2 else { return }
        reps.removeLast()
    }
}

extension Ledger {
    /// What the list shows for a series: "40 kg × 8 + 6 + 4", loads only once logged (or typed and kept, `preset`).
    func seriesSummary(_ series: SeriesRows, preset: SetDraft? = nil) -> String {
        let unit = self.unit(of: series.main?.exercise ?? "").rawValue
        if let preset {
            let loads = [Parse.number(preset.load)] + preset.minis.map { Parse.number($0.load) }
            let reps = [Int(preset.reps)] + preset.minis.map { Int($0.reps) }
            return SeriesText.summary(loads: loads, reps: reps, unit: unit)
        }
        return SeriesText.summary(loads: series.rows.map { $0.isDone ? $0.load : nil }, reps: series.rows.map(\.reps), unit: unit)
    }

    /// The line under a series in the list, after its type (see `SeriesStyle.captionType`): the pause between
    /// parts, the same series last time and the rest after it.
    func seriesNote(_ series: SeriesRows) -> String {
        guard let main = series.main, let tail = series.rows.last else { return "" }
        let block = series.rows.count > 1
        var parts: [String] = []
        if block, main.isDone, let pause = main.rest { parts.append("pausa \(Fmt.duration(Double(pause)))") }
        // Last time, as far as the same series had the same parts.
        let lasts = series.rows.map { lastSet(for: $0) }
        let known = lasts.prefix { $0 != nil }.compactMap { $0 }
        if !known.isEmpty {
            parts.append("última " + SeriesText.summary(loads: known.map(\.load), reps: known.map(\.reps), unit: nil))
        } else if let day = main.day, previousDay(exercise: main.exercise, before: day) != nil {
            parts.append(main.isDone && !main.isWarmup ? "série nova" : "sem essa série na última vez")
        } else {
            parts.append("1ª vez")
        }
        if block, let rest = tail.rest {
            parts.append("desc. \(Fmt.duration(Double(rest)))")
        } else if block, let pending = tail.pendingRest {
            parts.append("desc. \(Fmt.duration(Double(pending))) não gravado")
        }
        return parts.joined(separator: " · ")
    }

    /// The series `x` belongs to in its workout: the set and its drop or rest-pause parts (3, 3.1, 3.2).
    func block(of x: SetRow) -> [SetRow] {
        guard let day = x.day,
              let group = groups(sessionRows(day: day, routine: x.routine)).first(where: { g in g.rows.contains { $0.row == x.row } }),
              let series = SeriesRows.split(group.rows).first(where: { s in s.rows.contains { $0.row == x.row } })
        else { return [x] }
        return series.rows
    }

    /// The pause offered between the parts of a drop or rest-pause: the last one recorded for the exercise,
    /// else 10 s for a drop and 15 s for a rest-pause.
    func chainPause(kind: String, exercise: String, before day: String) -> Int {
        lastChainPause(kind: kind, exercise: exercise, before: day) ?? ChainParts.defaultPause(kind)
    }

    /// What the editor opens with for the series of `tapped`: the set, its parts, type, pause and rest.
    /// `day` stands in for a row without a date.
    func blockDraft(for tapped: SetRow, day fallback: String) -> SetDraft {
        let block = self.block(of: tapped)
        let main = block.first ?? tapped
        let parts = Array(block.dropFirst())
        let tail = block.last ?? main
        let style = SeriesStyle(kinds: block.map(\.kind))
        let last = lastSet(for: main)
        let load = main.load ?? last?.load
        let unit = self.unit(of: main.exercise)
        let day = main.day ?? fallback

        var d = SetDraft(
            row: main,
            last: last,
            load: Fmt.loadInput(load),
            reps: String(main.reps ?? last?.reps ?? 10),
            kind: style.technique.sheetValue,
            unit: unit,
            step: unit.defaultStep(for: load),
            rest: (tail.rest ?? tail.pendingRest).map { Fmt.duration(Double($0)) } ?? ""
        )
        d.toFailure = style.toFailure
        guard style.chains else { return d }

        var previousLoad = load
        var previousReps = main.reps ?? last?.reps ?? 10
        for (i, p) in parts.enumerated() {
            let suggested = ChainParts.nextPart(kind: d.kind, load: previousLoad, reps: previousReps, first: i == 0, unit: unit)
            let partLoad = p.load ?? lastSet(for: p)?.load ?? suggested.load
            let partReps = p.reps ?? suggested.reps
            d.minis.append(MiniSet(load: Fmt.loadInput(partLoad), reps: String(partReps)))
            previousLoad = partLoad
            previousReps = partReps
        }
        if d.minis.isEmpty { d.addPart() }
        // With parts saved, the set's rest is the pause between them.
        let saved = parts.isEmpty ? nil : main.rest
        d.pause = Fmt.duration(Double(saved ?? chainPause(kind: d.kind, exercise: main.exercise, before: day)))
        d.openPart = parts.firstIndex { $0.row == tapped.row }
        return d
    }
}
