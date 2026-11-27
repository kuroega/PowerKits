import Charts
import SwiftUI

// MARK: - Settings

enum Preferences {
    static let capacityKey = "pk.capacityWh"
    /// iPhone 16 Pro ≈ 13.9 Wh (3,582 mAh × 3.88 V).
    static let defaultCapacityWh = 13.9
}

struct SettingsView: View {
    @AppStorage(Preferences.capacityKey) private var capacityWh = Preferences.defaultCapacityWh

    var body: some View {
        Form {
            Section {
                LabeledContent("Battery capacity") {
                    HStack {
                        TextField("Capacity", value: $capacityWh, format: .number.precision(.fractionLength(1)))
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                        Text("Wh")
                        Stepper("", value: $capacityWh, in: 5...30, step: 0.1).labelsHidden()
                    }
                }
            } footer: {
                Text("Used for battery-life estimates and \"% of a charge\". Find your model's rated capacity (mAh × 3.85 V ÷ 1000). iPhone 16 Pro is about 13.9 Wh.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .padding(.vertical, 8)
    }
}

// MARK: - Page scaffold

/// A scrolling page with a title, the shared range picker, and content.
struct Page<Content: View>: View {
    let title: String
    let subtitle: String
    @Binding var span: Span
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title2.bold())
                        Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    SpanPicker(span: $span)
                }
                content
            }
            .padding(20)
        }
    }
}

struct SpanPicker: View {
    @Binding var span: Span

    var body: some View {
        Picker("Range", selection: $span) {
            ForEach(Span.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 320)
    }
}

/// A titled card.
struct Card<Content: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        GroupBox {
            content.padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

struct Stat: View {
    let title: String
    let value: String
    var detail: String = ""
    var tint: Color? = nil
    var help: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(tint ?? .primary)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
        .help(help ?? "")
    }
}

struct ShareBar: View {
    let fraction: Double

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(Color.accentColor).frame(width: max(2, g.size.width * min(1, fraction)))
                }
            }
            .frame(height: 6)
            Text(String(format: "%.1f%%", fraction * 100)).font(.caption).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
        }
    }
}

/// "+12%" / "−8%" with colour: more energy is worse.
struct ChangeLabel: View {
    let change: Double?

    var body: some View {
        if let change {
            Text(Fmt.percentChange(change))
                .monospacedDigit()
                .foregroundStyle(abs(change) < 0.05 ? Color.secondary : change > 0 ? Color.orange : Color.green)
        } else {
            Text("new").foregroundStyle(.orange)
        }
    }
}

// MARK: - Charts

struct EnergyChart: View {
    let points: [SeriesPoint]
    let bucket: Bucket
    let order: [String]

    static let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .yellow]
    private var domain: [String] { order.filter { s in points.contains { $0.series == s } } }

    var body: some View {
        Chart(points) { p in
            BarMark(x: .value("Time", p.start, unit: bucket == .hour ? .hour : .day),
                    y: .value("Energy", p.energy / 1000))
                .foregroundStyle(by: .value("App", p.series))
        }
        .chartForegroundStyleScale(domain: domain, range: domain.enumerated().map { i, s in
            s == "Other" ? Color.gray.opacity(0.35) : Self.palette[i % Self.palette.count]
        })
        .chartYAxisLabel("Wh")
        .chartLegend(position: .bottom, alignment: .leading)
        .chartXAxis { timeAxis(bucket) }
    }
}

/// Time axis: every 3 hours for hourly charts, about 8 date labels otherwise.
@AxisContentBuilder
func timeAxis(_ bucket: Bucket) -> some AxisContent {
        if bucket == .hour {
            AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                AxisGridLine(); AxisValueLabel(format: .dateTime.hour())
            }
        } else {
            AxisMarks(values: .automatic(desiredCount: 8)) { _ in
                AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
}

/// Average power by hour of day, on-screen vs background.
struct HourProfileChart: View {
    let profile: [(foreground: Double, background: Double)]

    var body: some View {
        Chart {
            ForEach(0..<24, id: \.self) { h in
                BarMark(x: .value("Hour", h), y: .value("mW", profile[h].foreground))
                    .foregroundStyle(by: .value("Kind", "On screen"))
                BarMark(x: .value("Hour", h), y: .value("mW", profile[h].background))
                    .foregroundStyle(by: .value("Kind", "Background"))
            }
        }
        .chartForegroundStyleScale(["On screen": Color.blue, "Background": Color.orange])
        .chartXScale(domain: -0.5...23.5)
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, through: 21, by: 3))) { v in
                AxisGridLine()
                AxisValueLabel { if let h = v.as(Int.self) { Text(String(format: "%02d:00", h)) } }
            }
        }
        .chartYAxisLabel("avg mW")
        .chartLegend(position: .top, alignment: .trailing)
    }
}

/// Weekday × hour heatmap of average power.
///
/// One hue, light → dark (a sequential ramp, never a rainbow). The scale tops out at the
/// 95th percentile so one extreme hour doesn't wash out the rest; cells above it use the
/// darkest step. Cells are separated by a small surface gap, and hovering shows the value.
struct HeatmapChart: View {
    let grid: [[Double?]]
    static let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let fullWeekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    @Environment(\.colorScheme) private var scheme
    @State private var hovered: Cell?

    struct Cell: Identifiable, Equatable {
        let weekday: Int, hour: Int, value: Double?
        var id: Int { weekday * 24 + hour }
    }

    /// Gap between cells, as a fraction of a cell.
    private static let gapX = 0.045, gapY = 0.06

    var body: some View {
        let cells = (0..<7).flatMap { w in (0..<24).map { h in Cell(weekday: w, hour: h, value: grid[w][h]) } }
        let values = cells.compactMap(\.value).sorted()
        let top = max(Analytics.percentile(values, 0.95), 1)
        let clipped = (values.last ?? 0) > top * 1.001

        VStack(alignment: .leading, spacing: 10) {
            Chart(cells) { c in
                RectangleMark(xStart: .value("Hour", Double(c.hour) + Self.gapX), xEnd: .value("Hour", Double(c.hour + 1) - Self.gapX),
                              yStart: .value("Day", Double(6 - c.weekday) + Self.gapY), yEnd: .value("Day", Double(7 - c.weekday) - Self.gapY))
                    .foregroundStyle(c.value.map { color($0 / top) } ?? emptyColor)
                    .cornerRadius(3)
            }
            .chartXScale(domain: 0...24)
            .chartYScale(domain: 0...7)
            .chartXAxis {
                AxisMarks(values: (0..<24).map { Double($0) + 0.5 }) { v in
                    if let x = v.as(Double.self), Int(x) % 3 == 0 {
                        AxisValueLabel(centered: false) { Text(String(format: "%02d", Int(x))).font(.caption2.monospacedDigit()) }
                    }
                }
            }
            .chartYAxis {
                // Monday at the top: row y = 6 - weekday, labelled at the row centre.
                AxisMarks(position: .leading, values: (0..<7).map { Double($0) + 0.5 }) { v in
                    AxisValueLabel {
                        if let y = v.as(Double.self) { Text(Self.weekdays[6 - Int(y)]).font(.caption) }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let frame = proxy.plotFrame.map({ geo[$0] }) {
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                            .onContinuousHover { phase in
                                guard case .active(let point) = phase else { hovered = nil; return }
                                let h = Int((point.x / frame.width * 24).rounded(.down))
                                let w = Int((point.y / frame.height * 7).rounded(.down))   // Monday is the top row
                                guard (0..<24).contains(h), (0..<7).contains(w) else { hovered = nil; return }
                                hovered = Cell(weekday: w, hour: h, value: grid[w][h])
                            }
                        if let c = hovered {
                            let cw = frame.width / 24, ch = frame.height / 7
                            let rect = CGRect(x: frame.minX + CGFloat(c.hour) * cw, y: frame.minY + CGFloat(c.weekday) * ch, width: cw, height: ch)
                                .insetBy(dx: cw * Self.gapX, dy: ch * Self.gapY)
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(Color.primary, lineWidth: 2)
                                .frame(width: rect.width + 2, height: rect.height + 2)
                                .position(x: rect.midX, y: rect.midY)
                                .allowsHitTesting(false)
                            tooltip(c)
                                .position(x: min(max(rect.midX, frame.minX + 140), frame.maxX - 140),
                                          y: c.weekday < 3 ? rect.maxY + 34 : rect.minY - 34)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }

            legend(top: top, clipped: clipped)
        }
        #if DEBUG
        .task {   // screenshots: -previewHover "weekday,hour"
            let p = UserDefaults.standard.string(forKey: "previewHover")?.split(separator: ",").compactMap { Int($0) }
            try? await Task.sleep(for: .seconds(5))
            if let p, p.count == 2 { hovered = Cell(weekday: p[0], hour: p[1], value: grid[p[0]][p[1]]) }
        }
        #endif
    }

    private func tooltip(_ c: Cell) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(c.value.map(Fmt.power) ?? "No data").font(.callout.weight(.semibold)).monospacedDigit()
            Text("\(Self.fullWeekdays[c.weekday]) \(String(format: "%02d:00–%02d:00", c.hour, (c.hour + 1) % 24))")
                .font(.caption).foregroundStyle(.secondary)
            if let v = c.value {
                Text("≈ \(Fmt.energy(v)) in that hour, on average").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        }
        .fixedSize()
    }

    private func legend(top: Double, clipped: Bool) -> some View {
        HStack(spacing: 8) {
            Text("0").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 2) {
                ForEach(0..<9, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(color(Double(i) / 8)).frame(width: 16, height: 10)
                }
            }
            Text((clipped ? "≥ " : "") + Fmt.power(top)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            Text("average power").font(.caption2).foregroundStyle(.tertiary)
            Spacer()
            if (0..<7).contains(where: { w in grid[w].contains { $0 == nil } }) {
                RoundedRectangle(cornerRadius: 2).fill(emptyColor).frame(width: 16, height: 10)
                Text("no data").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Colour

    /// Sequential blue ramp (steps 100…700), light → dark. In dark mode the order flips so
    /// low values recede into the dark surface and high values come forward.
    private static let rampHex: [Int] = [
        0xcde2fb, 0xb7d3f6, 0x9ec5f4, 0x86b6ef, 0x6da7ec, 0x5598e7, 0x3987e5,
        0x2a78d6, 0x256abf, 0x1c5cab, 0x184f95, 0x104281, 0x0d366b,
    ]
    private static let ramp: [(Double, Double, Double)] = rampHex.map { hex in
        let r = Double((hex >> 16) & 0xff), g = Double((hex >> 8) & 0xff), b = Double(hex & 0xff)
        return (r / 255, g / 255, b / 255)
    }

    private func color(_ t: Double) -> Color {
        let t = max(0, min(1, t))
        let u = scheme == .dark ? 1 - t : t
        let pos = u * Double(Self.ramp.count - 1)
        let i = min(Int(pos), Self.ramp.count - 2), f = pos - Double(i)
        let a = Self.ramp[i], b = Self.ramp[i + 1]
        return Color(.sRGB, red: a.0 + (b.0 - a.0) * f, green: a.1 + (b.1 - a.1) * f, blue: a.2 + (b.2 - a.2) * f)
    }

    private var emptyColor: Color { Color.gray.opacity(scheme == .dark ? 0.18 : 0.12) }
}

// MARK: - Donut

/// Parts of a whole: a few slices (≤ 6, the rest folded into "Other"), legend with values,
/// total in the middle; hovering a slice shows its value there instead.
struct DonutChart: View {
    struct Slice: Identifiable, Hashable {
        let id: String
        let label: String
        let value: Double
        let color: Color
        var symbol: String? = nil
    }

    let slices: [Slice]
    let centerTitle: String
    /// Legend under the ring instead of beside it, for narrow cards.
    var stacked = false
    var format: (Double) -> String = Fmt.energy

    @State private var selectedAngle: Double?

    private var total: Double { slices.reduce(0) { $0 + $1.value } }

    private var selected: Slice? {
        guard let a = selectedAngle else { return nil }
        var run = 0.0
        for s in slices { run += s.value; if a <= run { return s } }
        return nil
    }

    var body: some View {
        if stacked {
            VStack(alignment: .center, spacing: 12) { ring; legend }
        } else {
            HStack(alignment: .center, spacing: 18) { ring; legend }
        }
    }

    private var ring: some View {
            Chart(slices) { s in
                SectorMark(angle: .value("Energy", s.value), innerRadius: .ratio(0.62), angularInset: 1.5)
                    .cornerRadius(3)
                    .foregroundStyle(s.color)
                    .opacity(selected == nil || selected == s ? 1 : 0.35)
            }
            .chartAngleSelection(value: $selectedAngle)
            #if DEBUG
            .task {   // screenshots: -previewSlice <index>
                let i = UserDefaults.standard.integer(forKey: "previewSlice")
                try? await Task.sleep(for: .seconds(5))
                if i > 0, i <= slices.count { selectedAngle = slices.prefix(i - 1).reduce(0) { $0 + $1.value } + slices[i - 1].value / 2 }
            }
            #endif
            .chartLegend(.hidden)
            .chartBackground { proxy in
                GeometryReader { geo in
                    if let frame = proxy.plotFrame.map({ geo[$0] }) {
                        VStack(spacing: 1) {
                            Text(selected?.label ?? centerTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text(format(selected?.value ?? total)).font(.title3.weight(.semibold)).monospacedDigit()
                            if let s = selected, total > 0 {
                                Text(String(format: "%.1f%%", s.value / total * 100)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: frame.width * 0.55)
                        .position(x: frame.midX, y: frame.midY)
                    }
                }
            }
            .frame(width: 150, height: 150)
    }

    private var legend: some View {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(slices) { s in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(s.color).frame(width: 10, height: 10)
                        if let symbol = s.symbol { Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 16) }
                        Text(s.label).lineLimit(1).truncationMode(.tail).layoutPriority(-1)
                        Spacer(minLength: 8)
                        Text(format(s.value)).monospacedDigit().fixedSize()
                        Text(String(format: "%.0f%%", total > 0 ? s.value / total * 100 : 0))
                            .monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing).fixedSize()
                    }
                    .font(.callout)
                    .opacity(selected == nil || selected == s ? 1 : 0.5)
                }
            }
    }

    /// Top `count` items by value, the rest as "Other" (grey).
    static func slices(from items: [(id: String, value: Double)], count: Int = 5, colors: [Color] = EnergyChart.palette) -> [Slice] {
        let sorted = items.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        var out = sorted.prefix(count).enumerated().map { i, it in
            Slice(id: it.id, label: AppNames.name(for: it.id), value: it.value, color: colors[i % colors.count], symbol: AppNames.symbol(for: it.id))
        }
        let rest = sorted.dropFirst(count).reduce(0) { $0 + $1.value }
        if rest > 0 { out.append(Slice(id: "other", label: "Other", value: rest, color: Color.gray.opacity(0.35), symbol: "ellipsis.circle")) }
        return out
    }
}

// MARK: - Dumbbell

/// Two values per row joined by a line: before → after. The "after" dot is filled and coloured
/// by direction; the "before" dot is hollow grey. Change is labelled at the end of each row.
struct DumbbellChart: View {
    struct Row: Identifiable {
        let id: String
        let label: String
        let before: Double
        let after: Double
        /// Text at the end of the row; defaults to the percentage change.
        var note: String? = nil
        var change: Double? { before > 0 ? (after - before) / before : nil }
    }

    let rows: [Row]
    var beforeLabel = "Previous"
    var afterLabel = "This period"
    /// Values are mWh; plotted in Wh.
    var scale = 1000.0
    var unit = "Wh"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                legendDot(filled: false, color: .gray, text: beforeLabel)
                if rows.contains(where: { $0.after < $0.before }) {
                    legendDot(filled: true, color: .orange, text: "\(afterLabel): higher")
                    legendDot(filled: true, color: .blue, text: "lower")
                } else {
                    legendDot(filled: true, color: .orange, text: afterLabel)
                }
            }
            .font(.caption)
            Chart(rows) { r in
                RuleMark(xStart: .value(unit, r.before / scale), xEnd: .value(unit, r.after / scale), y: .value("App", r.label))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .lineStyle(.init(lineWidth: 3, lineCap: .round))
                PointMark(x: .value(unit, r.before / scale), y: .value("App", r.label))
                    .symbol { Circle().strokeBorder(Color.gray, lineWidth: 2).background(Circle().fill(.background)).frame(width: 10, height: 10) }
                PointMark(x: .value(unit, r.after / scale), y: .value("App", r.label))
                    .symbol { Circle().fill(r.after >= r.before ? Color.orange : Color.blue).frame(width: 11, height: 11) }
                    .annotation(position: r.after >= r.before ? .trailing : .leading, spacing: 6) {
                        Text(r.note ?? r.change.map(Fmt.percentChange) ?? "new").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
            }
            .chartXAxisLabel(unit)
            .chartYAxis { AxisMarks(position: .leading) { AxisValueLabel().font(.callout) } }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartPlotStyle { $0.padding(.horizontal, 28) }
            .frame(height: CGFloat(max(rows.count, 1)) * 38 + 40)
        }
    }

    private func legendDot(filled: Bool, color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            if filled { Circle().fill(color).frame(width: 9, height: 9) }
            else { Circle().strokeBorder(color, lineWidth: 2).frame(width: 9, height: 9) }
            Text(text).foregroundStyle(.secondary)
        }
    }
}

extension Fmt {
    /// mW -> "450 mW" / "1.23 W".
    static func power(_ mW: Double) -> String {
        mW >= 1000 ? String(format: "%.2f W", mW / 1000) : String(format: "%.0f mW", mW)
    }

    static func percentChange(_ c: Double) -> String {
        let p = Int((c * 100).rounded())
        return p > 0 ? "+\(p)%" : p < 0 ? "−\(-p)%" : "0%"
    }

    static func hoursDuration(_ h: Double) -> String {
        guard h.isFinite else { return "—" }
        return h >= 48 ? String(format: "%.1f days", h / 24) : String(format: "%.0f h", h)
    }
}
