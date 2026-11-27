import Charts
import SwiftUI

struct DashboardView: View {
    let dataset: ImportedDataset
    @AppStorage("pk.span") private var span: Span = .week
    @State private var selection: AppTotal.ID?
    @State private var sortOrder = [KeyPathComparator(\AppTotal.total, order: .reverse)]

    private static let topCount = 6

    var body: some View {
        let query = EnergyQuery(dataset: dataset)
        let hours = query.hours(in: span)
        let totals = query.appTotals(hours)
        let grand = totals.reduce(0) { $0 + $1.total }
        let top = selection.map { [$0] } ?? totals.prefix(Self.topCount).map(\.id)
        let series = query.series(hours, bucket: span.bucket, top: top)
            .filter { selection == nil || $0.series != "Other" }
        let screen = query.screenTime(hours)

        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Picker("Range", selection: $span) {
                    ForEach(Span.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 340)
                Spacer()
                if let id = selection {
                    Button { selection = nil } label: {
                        Label("Showing \(AppNames.name(for: id)) only", systemImage: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                }
            }

            StatsRow(grand: grand, hours: hours.count, screen: screen, topApp: totals.first, grandForShare: grand)

            GroupBox {
                EnergyChart(points: series, bucket: span.bucket, order: top.map(AppNames.name(for:)) + ["Other"])
                    .frame(height: 220)
                    .padding(.top, 4)
            } label: {
                Text(span.bucket == .hour ? "Energy per hour" : "Energy per day").font(.headline)
            }

            Table(totals.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
                TableColumn("App", value: \.name) { t in
                    Label(t.name, systemImage: t.symbol)
                        .help(t.id)
                }
                .width(min: 180, ideal: 240)
                TableColumn("Energy", value: \.total) { t in
                    Text(Fmt.energy(t.total)).monospacedDigit()
                }
                .width(90)
                TableColumn("Share") { t in
                    ShareBar(fraction: grand > 0 ? t.total / grand : 0)
                }
                .width(min: 120, ideal: 160)
                TableColumn("On screen", value: \.foreground) { t in
                    Text(Fmt.energy(t.foreground)).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(90)
                TableColumn("Background", value: \.background) { t in
                    Text(Fmt.energy(t.background)).monospacedDigit()
                        .foregroundStyle(t.total > 0 && t.background / t.total > 0.5 ? .orange : .secondary)
                }
                .width(90)
                TableColumn("Screen time", value: \.screenMinutes) { t in
                    Text(t.screenMinutes > 0 ? Fmt.minutes(t.screenMinutes) : "—").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(90)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
        }
        .padding(20)
    }
}

private struct StatsRow: View {
    let grand: Double
    let hours: Int
    let screen: (screen: Double, covered: Double)
    let topApp: AppTotal?
    let grandForShare: Double

    private var charges: String {
        let c = grand / PowerKitsConstants.batteryCapacityMWh
        return c >= 1 ? String(format: "≈ %.1f full charges", c) : "≈ \(Int((c * 100).rounded()))% of a full charge"
    }

    var body: some View {
        HStack(spacing: 12) {
            Stat(title: "Total energy", value: Fmt.energy(grand), detail: charges)
            Stat(title: "Average power", value: String(format: "%.2f W", hours > 0 ? grand / 1000 / Double(hours) : 0),
                 detail: "\(Fmt.days(TimeInterval(hours) * 3600)) shown")
            Stat(title: "Screen on", value: Fmt.minutes(screen.screen),
                 detail: screen.covered > 0 ? "\(Int((screen.screen / screen.covered * 100).rounded()))% of the time" : "")
            Stat(title: "Top app", value: topApp?.name ?? "—",
                 detail: topApp.map { "\(Int(($0.total / max(grandForShare, 1) * 100).rounded()))% · \(Fmt.energy($0.total))" } ?? "")
        }
    }
}

private struct Stat: View {
    let title: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }
}

private struct ShareBar: View {
    let fraction: Double

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(Color.accentColor).frame(width: max(2, g.size.width * fraction))
                }
            }
            .frame(height: 6)
            Text(String(format: "%.1f%%", fraction * 100)).font(.caption).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
        }
    }
}

struct EnergyChart: View {
    let points: [SeriesPoint]
    let bucket: Bucket
    let order: [String]

    private static let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .yellow]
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
        .chartXAxis {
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
    }
}

enum PowerKitsConstants {
    /// Rough iPhone battery capacity used for the "% of a full charge" hint (iPhone 16 Pro ≈ 13.9 Wh).
    static let batteryCapacityMWh = 13_900.0
}
