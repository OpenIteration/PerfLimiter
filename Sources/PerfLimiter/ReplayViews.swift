// ReplayViews.swift — the Replay page: go back to an instant, read everything that was recorded then, pin two
// moments and compare them. It only reads. Nothing in the Replay files knows the app's model, its settings or the helper.
import SwiftUI
import PerfLimiterCore

struct ReplayPage: View {
    @ObservedObject var desk: ReplayDesk
    /// When the app last had a reading. Only a sign to look again while Live; Replay has no timer of its own.
    var newest = Date()
    /// Shows this same instant in the picture of the Mac.
    var inside: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            ReplayBanner(desk: desk, now: max(newest, desk.now))
            Form {
                Section {
                    ReplayRangeRow(desk: desk)
                    ReplayLanes(desk: desk)
                    ReplayControls(desk: desk, inside: inside)
                    if desk.timeline.isEmpty, desk.shown {
                        small("Nothing was recorded in this time. PerfLimiter records while it is open; choose a longer time to look further back.")
                    }
                    small(legend)
                }
                Section { ReplayMomentTable(desk: desk) } header: { Text(desk.isLive ? "Readings" : "At this moment") }
                Section { ReplayChangeView(desk: desk) } header: { Text("What changed?") }
                Section { DisclosureGroup("The same as a table") { ReplayTable(desk: desk) } }
            }
            .formStyle(.grouped)
        }
        .onAppear { desk.show() }
        .onDisappear { desk.rest() }
        .onChange(of: newest) { desk.follow() }
    }

    private var legend: String {
        let t = desk.timeline
        var out = "Line: the reading. Pale band: lowest to highest. Dashed: estimated. Grey: nothing was read (asleep, or PerfLimiter closed), and no line is drawn across it."
        if t.hasMinutes, let from = t.readingsFrom { out += " Before \(desk.label(from)) one figure per minute is kept; after it, every reading." }
        else if t.hasMinutes { out += " One figure per minute is kept for this time." }
        if t.has(.memoryPressure) { out += " The strip under Memory is the memory pressure, orange above normal." }
        return out
    }
}

private func small(_ text: String) -> some View {
    Text(text).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
}

/// Always in sight above the page, so that the past is never taken for the present.
struct ReplayBanner: View {
    @ObservedObject var desk: ReplayDesk
    let now: Date
    var help = "Also: the Escape key while the chart has the keyboard."
    var body: some View {
        HStack(spacing: 10) {
            if desk.isLive {
                Label("Live", systemImage: "dot.radiowaves.left.and.right").scaledFont(.headline).foregroundStyle(Ink.free)
                Text("Drag the chart, or click it and use the arrow keys, to go back in time.").scaledFont(.caption).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                Label("REPLAY, the past", systemImage: "clock.arrow.circlepath").scaledFont(.headline).foregroundStyle(Ink.limited).fixedSize()
                VStack(alignment: .leading, spacing: 0) {
                    Text(ReplayTime.full(desk.instant)).scaledFont(.callout.weight(.semibold).monospacedDigit())
                    Text(ReplayWords.span(now.timeIntervalSince(desk.instant)) + " ago. Looking back changes no setting.").scaledFont(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Back to Live") { desk.backToLive() }.buttonStyle(.borderedProminent).fixedSize().help(help)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .background(desk.isLive ? AnyShapeStyle(.clear) : AnyShapeStyle(Palette.limited.opacity(0.14)))
        .overlay(alignment: .bottom) { Rectangle().fill(desk.isLive ? AnyShapeStyle(.separator) : AnyShapeStyle(Ink.limited)).frame(height: desk.isLive ? 1 : 2) }
        .accessibilityElement(children: .contain)
    }
}

private struct ReplayRangeRow: View {
    @ObservedObject var desk: ReplayDesk
    var body: some View {
        Picker("Time shown", selection: Binding(get: { desk.range }, set: { desk.choose($0) })) {
            ForEach(ReplayDesk.ranges, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .help("While you look back, another time keeps the same moment in view.")
    }
}

/// Steps between notes, and the pins. Every one has a key too.
private struct ReplayControls: View {
    @ObservedObject var desk: ReplayDesk
    let inside: (() -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { notes; pins }
                VStack(alignment: .leading, spacing: 6) { notes; pins }
            }
            .controlSize(.small)
            if let inside {
                Button(action: inside) { Label("Show this moment inside the Mac", systemImage: "cube.transparent") }.controlSize(.small).fixedSize().disabled(desk.isLive)
                    .help(desk.isLive ? "Go back to a moment first." : "Opens the picture of this Mac with what was read at this moment. It changes no setting.")
            }
            let here = desk.notesHere
            ForEach(here.prefix(4)) { e in
                Text("\(desk.label(e.time)) · \(e.text)").scaledFont(.caption).copyable(e.text).fixedSize(horizontal: false, vertical: true)
            }
            if here.count > 4 { small("and \(here.count - 4) more at this moment, in the table below") }
            if here.isEmpty { small("No note at or before this moment in the time shown.") }
        }
    }
    private var notes: some View {
        HStack(spacing: 6) {
            Button { desk.toNote(next: false) } label: { Label("Previous note", systemImage: "backward.end") }.disabled(desk.previousNote == nil)
                .help("Goes to the note before this moment. Option and the left arrow key do the same.")
            Button { desk.toNote(next: true) } label: { Label("Next note", systemImage: "forward.end") }.disabled(desk.nextNote == nil)
                .help("Goes to the next note. Option and the right arrow key do the same.")
        }
        .fixedSize()
    }
    private var pins: some View {
        HStack(spacing: 6) {
            Button(desk.a == nil ? "Pin A" : "Pin A here") { desk.pin(.a) }.help("Keeps this moment to compare with. The A key does the same.")
            Button(desk.b == nil ? "Pin B" : "Pin B here") { desk.pin(.b) }.help("Keeps a second moment. The B key does the same.")
            if desk.a != nil || desk.b != nil { Button("Remove pins") { desk.unpin() } }
        }
        .fixedSize()
    }
}

/// Every metric at the cursor, and beside it at A and B.
struct ReplayMomentTable: View {
    @ObservedObject var desk: ReplayDesk
    @Environment(\.textScale) private var textScale

    var body: some View {
        let here = desk.moment, a = desk.a, b = desk.b
        let rows = HistoryMetric.replayOrder.filter { m in desk.timeline.has(m) || a?.readings[m] != nil || b?.readings[m] != nil }
        // One of them on another day: then every one says its day. Two clock times alone would look a moment apart.
        let day = ([here, a, b].compactMap { $0 }).contains { !desk.isToday($0.instant) }
        if rows.isEmpty { small("No readings to show.") } else {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                GridRow(alignment: .lastTextBaseline) {
                    Text("Reading")
                    Text(desk.isLive ? "Now" : (day ? ReplayTime.day(here.instant) + "\n" : "") + ReplayTime.clock(here.instant)).fixedSize()
                    if let a { pinned("A", a, .a, day: day) }
                    if let b { pinned("B", b, .b, day: day) }
                    if a == nil || b == nil { Color.clear.frame(height: 1).gridCellUnsizedAxes(.vertical) }
                    if a != nil, b != nil { Text("From A to B").frame(maxWidth: .infinity, alignment: .leading) }
                }
                .scaledFont(.caption.weight(.semibold).monospacedDigit())
                ForEach(rows, id: \.self) { m in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow(alignment: .firstTextBaseline) {
                        Text(m.title).fixedSize(horizontal: false, vertical: true)
                        cell(m, here, wide: a == nil && b == nil)
                        if let a { cell(m, a, wide: false) }
                        if let b { cell(m, b, wide: false) }
                        if let a, let b { Text(ReplayWords.difference(m, from: a, to: b)).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true) }
                    }
                    .scaledFont(.caption.monospacedDigit())
                    .accessibilityElement(children: .combine)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if a == nil || b == nil { small(a == nil && b == nil ? "Pin two moments to see them side by side." : "Pin the other moment to see the difference.") }
        }
    }
    private func pinned(_ name: String, _ m: ReplayMoment, _ p: ReplayDesk.Pin, day: Bool) -> some View {
        Button { desk.jump(to: p) } label: { Text(name + " · " + (day ? ReplayTime.day(m.instant) + "\n" : "") + ReplayTime.clock(m.instant)).underline().multilineTextAlignment(.leading).fixedSize() }
            .buttonStyle(.plain).help("Go to \(name), \(ReplayTime.full(m.instant)).").accessibilityLabel("Go to pin \(name), \(ReplayTime.full(m.instant))")
    }
    /// With room beside it the note stands on the same line.
    @ViewBuilder private func cell(_ m: HistoryMetric, _ at: ReplayMoment, wide: Bool) -> some View {
        if let r = at.readings[m] {
            let note = ReplayWords.note(r, m)
            let figure = Text(ReplayWords.value(r, m)).fontWeight(.medium), rest = Text(note).foregroundStyle(Ink.muted)
            if note.isEmpty { figure }
            else if wide, textScale <= 1.3 { HStack(alignment: .firstTextBaseline, spacing: 10) { figure.frame(minWidth: 70, alignment: .leading); rest } }
            else { VStack(alignment: .leading, spacing: 0) { figure; rest.fixedSize(horizontal: false, vertical: true) } }
        } else { Text(ReplayWords.missing(m, in: at)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
    }
}

/// One stretch beside the one just before it. Differences, and what was noted; never a reason.
struct ReplayChangeView: View {
    @ObservedObject var desk: ReplayDesk
    @StateObject private var more = More()
    final class More: ObservableObject { @Published var notes = false }

    var body: some View {
        Picker("Compare", selection: Binding(get: { desk.span }, set: { desk.compare($0) })) {
            ForEach(ReplayDesk.spans(desk.range), id: \.self) { s in
                if case .last(let seconds) = s { Text("\(ReplayWords.span(seconds)) up to \(desk.isLive ? "now" : "this moment")").tag(s) }
            }
            if desk.a != nil, desk.b != nil { Text("From one pin to the other").tag(ReplayDesk.Span.pins) }
        }
        if desk.moving { small("Let go of the chart to compare.") }
        else if let c = desk.change { result(c) }
        else { small("Pin two different moments, or choose a stretch above.") }
    }

    @ViewBuilder private func result(_ c: ReplayChange) -> some View {
        let day = desk.showsDay || !desk.isToday(c.beforeFrom) || !desk.isToday(c.to)
        let label = { (d: Date) in ReplayTime.short(d, day: day, seconds: desk.showsSeconds) }
        VStack(alignment: .leading, spacing: 4) {
            Text("\(label(c.from)) to \(label(c.to)) (\(ReplayWords.span(c.length))), beside the same length before it").scaledFont(.callout.weight(.semibold).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
            Text(ReplayWords.summary(c)).scaledFont(.caption).fixedSize(horizontal: false, vertical: true)
            if c.wholeMinutes { small("Moved to whole minutes, because only minutes are kept for part of this time.") }
        }
        if !c.lines.isEmpty || !c.held.isEmpty {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                GridRow { Text("Mean"); Text("Before"); Text("In this stretch"); Text("Difference").frame(maxWidth: .infinity, alignment: .leading) }.scaledFont(.caption.weight(.semibold))
                ForEach(c.lines) { l in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow(alignment: .firstTextBaseline) {
                        Text(l.metric.title).fixedSize(horizontal: false, vertical: true)
                        Text(ReplayWords.mean(l.before, l.metric, estimated: l.estimatedBefore)); Text(ReplayWords.mean(l.during, l.metric, estimated: l.estimatedDuring))
                        verdict(l)
                    }
                    .scaledFont(.caption.monospacedDigit()).accessibilityElement(children: .combine)
                }
                ForEach(c.held) { h in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow(alignment: .firstTextBaseline) {
                        Text(h.metric.title).fixedSize(horizontal: false, vertical: true)
                        Text(ReplayWords.held(h.before, h.shareBefore, h.metric)).fixedSize(horizontal: false, vertical: true)
                        Text(ReplayWords.held(h.during, h.shareDuring, h.metric)).fixedSize(horizontal: false, vertical: true)
                        let d = ReplayWords.difference(h), clear = h.comparable && d != ReplayWords.same
                        Text(d).fontWeight(clear ? .semibold : .regular).foregroundStyle(clear ? AnyShapeStyle(.primary) : AnyShapeStyle(Ink.muted)).fixedSize(horizontal: false, vertical: true)
                    }
                    .scaledFont(.caption.monospacedDigit()).accessibilityElement(children: .combine)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(c.events.isEmpty ? "No note was recorded in this stretch." : c.events.count == 1 ? "1 note was recorded in this stretch:" : "\(c.events.count) notes were recorded in this stretch:")
                .scaledFont(.caption.weight(.semibold))
            ForEach(more.notes ? c.events : Array(c.events.prefix(5))) { e in
                Button { desk.move(to: e.time) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(label(e.time)).monospacedDigit().foregroundStyle(Ink.muted)
                        Text(e.text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .scaledFont(.caption).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Go to this moment.")
            }
            if c.events.count > 5 { Toggle("Show all \(c.events.count)", isOn: $more.notes).toggleStyle(.checkbox).scaledFont(.caption) }
            if !c.events.isEmpty { small(ReplayWords.coincidence) }
            if !c.eventsBefore.isEmpty { small("In the stretch before: \(c.eventsBefore.count == 1 ? "1 note" : "\(c.eventsBefore.count) notes").") }
            if c.eventsMayBeMissing { small("Only the newest \(HistoryStore.maxEvents) notes are kept, so some from this time are gone.") }
        }
    }
    private func verdict(_ l: ReplayChange.Line) -> some View {
        var clear = false
        if case .differs(let d) = l.verdict { clear = ReplayWords.difference(d, l.metric) != "no difference" }
        return Text(ReplayWords.verdict(l)).fontWeight(clear ? .semibold : .regular).foregroundStyle(clear ? AnyShapeStyle(.primary) : AnyShapeStyle(Ink.muted))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Everything the lanes show, in columns. Choosing a row goes to that moment.
struct ReplayTable: View {
    @ObservedObject var desk: ReplayDesk
    var body: some View { ReplayRows(timeline: desk.timeline, step: desk.range.step, day: desk.showsDay, seconds: desk.showsSeconds) { desk.move(to: $0) }.equatable() }

    /// A row in one sentence, for VoiceOver.
    static func line(_ r: ReplayTimeline.Row) -> String {
        let read = HistoryMetric.replayOrder.compactMap { m in r.means[m].map { "\(m.title) \(r.estimated.contains(m) ? "≈ " : "")\(ReplayWords.value($0, m))" } }
        return (read.isEmpty ? "no readings" : read.joined(separator: " · ")) + r.events.map { " · Note: \($0.text)" }.joined()
    }
    /// Tab-separated, for the clipboard: times and figures, and which of them were estimated. Notes stay out.
    static func text(_ rows: [ReplayTimeline.Row]) -> String {
        let metrics = HistoryMetric.replayOrder, iso = ISO8601DateFormatter()
        let head: [String] = ["from", "to"] + metrics.map { "\($0.title) (\($0.isLevel ? "1 normal, 2 warning, 4 critical" : $0.unit))" } + ["estimated"]
        return ([head] + rows.map { r -> [String] in
            let figures: [String] = metrics.map { m in r.means[m].map { String(format: "%.2f", $0) } ?? "" }
            let estimated: String = metrics.filter(r.estimated.contains).map(\.title).joined(separator: ", ")
            return [iso.string(from: r.start), iso.string(from: r.end)] + figures + [estimated]
        }).map { $0.joined(separator: "\t") }.joined(separator: "\n")
    }
    /// The names of the lanes, short enough for a column; the unit stands under them.
    static func column(_ m: HistoryMetric) -> String {
        switch m {
        case .cpuUsage, .cpuPower: return "CPU"
        case .gpuUsage, .gpuPower: return "GPU"
        case .systemPower: return "Mac"
        case .temperature: return "Chip"
        case .memoryUsed: return "Memory"
        case .memoryPressure: return "Pressure"
        case .fanSpeed: return "Fans"
        case .batteryCharge: return "Battery"
        case .cpuAsked: return "CPU limit"
        case .gpuAsked: return "GPU limit"
        case .gpuCap: return "GPU target"
        case .appBudgets: return "Budgets"
        }
    }
}

/// Worked out once per stretch, not whenever the cursor moves.
private struct ReplayRows: View, Equatable {
    let timeline: ReplayTimeline, step: Double, day: Bool, seconds: Bool
    let go: (Date) -> Void
    @Environment(\.textScale) private var textScale
    nonisolated static func == (a: Self, b: Self) -> Bool { a.timeline.id == b.timeline.id && a.step == b.step && a.day == b.day }

    private var timeWidth: CGFloat { (day ? seconds ? 140 : 118 : 78) * textScale }
    private var width: CGFloat { 66 * textScale }

    var body: some View {
        let rows = timeline.rows(every: step), metrics = HistoryMetric.replayOrder.filter(timeline.has)
        HStack {
            Button("Copy the table (\(rows.count) rows)") { Clipboard.write(ReplayTable.text(rows)) }.controlSize(.small)
            small("Means over \(ReplayWords.span(step)) each, newest first. ≈ estimated. Choose a row to go there.")
        }
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom, spacing: 0) {
                    ReplayRow.fixed(Text(" \nFrom").frame(width: timeWidth, alignment: .leading))
                    ForEach(metrics, id: \.self) { m in
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(ReplayTable.column(m)).multilineTextAlignment(.trailing)
                            Text(m.isLevel ? " " : m.unit).fontWeight(.regular).foregroundStyle(Ink.muted)
                        }
                        .frame(width: width, alignment: .trailing).help(m.title)
                    }
                }
                .scaledFont(.caption.weight(.semibold)).padding(.vertical, 5).accessibilityHidden(true)
                Divider()
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows.reversed()) { r in ReplayRow(row: r, metrics: metrics, day: day, seconds: seconds, timeWidth: timeWidth, width: width, go: go).equatable(); Divider().opacity(0.5) }
                    }
                }
                .frame(height: 240 * min(textScale, 1.5))
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 400 * textScale, alignment: .leading)
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator, lineWidth: 1))
    }

}

/// One row. A new reading changes the newest one, and the others are left as they are.
private struct ReplayRow: View, Equatable {
    let row: ReplayTimeline.Row, metrics: [HistoryMetric], day: Bool, seconds: Bool, timeWidth: CGFloat, width: CGFloat
    let go: (Date) -> Void
    @Environment(\.textScale) private var textScale
    nonisolated static func == (a: Self, b: Self) -> Bool { a.row == b.row && a.metrics == b.metrics && a.day == b.day && a.seconds == b.seconds && a.timeWidth == b.timeWidth && a.width == b.width }

    var body: some View {
        let r = row
        let time = ReplayTime.short(r.start, day: day, seconds: seconds), until = ReplayTime.short(r.end, day: day, seconds: seconds)
        return Button { go(r.isGap ? r.start : Date(timeIntervalSince1970: (r.start.timeIntervalSince1970 + r.end.timeIntervalSince1970) / 2)) } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Self.fixed(Text(time).foregroundStyle(Ink.muted).frame(width: timeWidth, alignment: .leading))
                    if r.isGap { Text("no readings until \(until)").foregroundStyle(Ink.muted) }
                    else { ForEach(metrics, id: \.self) { m in Text(figure(r, m)).frame(width: width, alignment: .trailing) } }
                }
                ForEach(r.events) { e in
                    Self.fixed(Label(e.text, systemImage: ReplayNoteMarks.symbol(e.kind)).foregroundStyle(Ink.limited).multilineTextAlignment(.leading)
                        .frame(maxWidth: 520 * textScale, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.leading, 12))
                }
            }
            .lineLimit(r.events.isEmpty ? 1 : nil).scaledFont(.caption.monospacedDigit()).padding(.vertical, 3).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Go to this moment.")
        .accessibilityLabel("\(time)\(r.isGap ? " to " + until : ""), \(ReplayTable.line(r))")
    }
    /// The unit stands above the column. Nothing at all there: not read, or no limit.
    private func figure(_ r: ReplayTimeline.Row, _ m: HistoryMetric) -> String {
        guard let v = r.means[m] else { return "–" }
        let text = ReplayWords.value(v, m)
        return (r.estimated.contains(m) ? "≈ " : "") + (m.isLevel ? text : String(text.prefix { $0 != " " }))
    }
    /// Stays at the left edge while the columns move under it.
    static func fixed(_ v: some View) -> some View {
        // Over the edge's margin too, or a column would show there.
        v.background(Color(nsColor: .textBackgroundColor).padding(.leading, -10))
            .visualEffect { content, proxy in content.offset(x: max(0, 10 - proxy.frame(in: .scrollView(axis: .horizontal)).minX)) }
            .zIndex(1)
    }
}

/// On the History page.
struct ReplayLink: View {
    let open: () -> Void
    var body: some View {
        HStack {
            Button { open() } label: { Label("Open Replay", systemImage: "clock.arrow.circlepath") }
            small("Every reading on one time axis: drag to a moment, pin two, and see what changed.")
        }
    }
}
