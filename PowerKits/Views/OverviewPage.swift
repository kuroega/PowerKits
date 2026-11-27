import Charts
import SwiftUI

struct OverviewPage: View {
    let context: AnalyticsContext
    @Binding var span: Span
    @AppStorage(Preferences.capacityKey) private var capacityWh = Preferences.defaultCapacityWh

    private static let topCount = 6

    var body: some View {
        let q = context.query, a = context.analytics, hours = context.hours
        let totals = q.appTotals(hours)
        let grand = totals.reduce(0) { $0 + $1.total }
        let previous = a.previous(of: hours).map { p in (0..<context.dataset.appCount).reduce(0.0) { s, i in s + p.reduce(0) { $0 + a.energy($1, i) } } }
        let screen = q.screenTime(hours)
        let covered = hours.filter(a.isCovered).count
        let days = a.days(hours).filter(\.isComplete)
        let daily = Analytics.summary(days.map(\.total))
        let model = a.screenModel(context.history)
        let capacity = capacityWh * 1000
        let top = totals.prefix(Self.topCount).map(\.id)

        Page(title: "Overview", subtitle: context.subtitle, span: $span) {
            HStack(spacing: 12) {
                Stat(title: "Total energy", value: Fmt.energy(grand),
                     detail: previous.map { p in p > 0 ? "\(Fmt.percentChange((grand - p) / p)) vs previous \(Fmt.days(TimeInterval(hours.count) * 3600))" : "" } ?? charges(grand, capacity))
                Stat(title: "Average power", value: Fmt.power(covered > 0 ? grand / Double(covered) : 0),
                     detail: "over \(covered) recorded hours")
                Stat(title: "Screen on", value: Fmt.minutes(screen.screen),
                     detail: screen.covered > 0 ? "\(Int((screen.screen / screen.covered * 100).rounded()))% of the time" : "")
                Stat(title: "Top app", value: totals.first?.name ?? "—",
                     detail: totals.first.map { "\(Int(($0.total / max(grand, 1) * 100).rounded()))% · \(Fmt.energy($0.total))" } ?? "")
            }

            HStack(spacing: 12) {
                Stat(title: "Typical day", value: daily.map { Fmt.energy($0.median) } ?? "—",
                     detail: daily.map { "median · \(Int(($0.median / capacity * 100).rounded()))% of a charge" } ?? "needs a full day",
                     help: "Median energy of complete days (20+ recorded hours) in this range.")
                Stat(title: "Heaviest day", value: daily.map { Fmt.energy($0.max) } ?? "—",
                     detail: days.max { $0.total < $1.total }.map { $0.day.formatted(.dateTime.weekday(.abbreviated).month().day()) } ?? "")
                Stat(title: "Standby time", value: model.map { Fmt.hoursDuration(capacity / max($0.idlePower, 1)) } ?? "—",
                     detail: model.map { "screen off · \(Fmt.power($0.idlePower))" } ?? "needs more data",
                     help: "From a regression of hourly energy on screen-on minutes over all history: the intercept is the drain with the screen off.")
                Stat(title: "Screen-on time", value: model.map { Fmt.hoursDuration(capacity / max($0.screenOnPower, 1)) } ?? "—",
                     detail: model.map { "continuous use · \(Fmt.power($0.screenOnPower))" } ?? "",
                     help: "Estimated battery life with the screen on continuously, at your average app mix.")
            }

            Card(title: context.span.bucket == .hour ? "Energy per hour" : "Energy per day", detail: "top \(Self.topCount) apps") {
                EnergyChart(points: q.series(hours, bucket: context.span.bucket, top: top), bucket: context.span.bucket,
                            order: top.map(AppNames.name(for:)) + ["Other"])
                    .frame(height: 240)
            }

            HStack(alignment: .top, spacing: 12) {
                Card(title: "Share of energy", detail: "top 5 apps · hover a slice") {
                    DonutChart(slices: DonutChart.slices(from: totals.map { ($0.id, $0.total) }), centerTitle: "Total")
                }
                Card(title: "Where the energy went") {
                    SplitRow(items: [
                        ("On screen", totals.reduce(0) { $0 + $1.foreground }, .blue),
                        ("Background", totals.reduce(0) { $0 + $1.background }, .orange),
                    ], total: grand)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                Card(title: "Daily energy distribution", detail: "\(daily?.count ?? 0) complete days") {
                    if let d = daily {
                        DistributionRow(summary: d)
                    } else {
                        Text("Choose a longer range to see the spread of daily use.").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func charges(_ mWh: Double, _ capacity: Double) -> String {
        let c = mWh / capacity
        return c >= 1 ? String(format: "≈ %.1f full charges", c) : "≈ \(Int((c * 100).rounded()))% of a full charge"
    }
}

/// Min · p25 · median · p75 · p90 · max as a box plot with labels.
struct DistributionRow: View {
    let summary: Analytics.Summary
    private var pad: Double { max(0.2, (summary.max - summary.min) / 1000 * 0.15) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Chart {
                RuleMark(xStart: .value("Min", summary.min / 1000), xEnd: .value("Max", summary.max / 1000), y: .value("", 0))
                    .foregroundStyle(.secondary)
                BarMark(xStart: .value("P25", summary.p25 / 1000), xEnd: .value("P75", summary.p75 / 1000), y: .value("", 0), height: 18)
                    .foregroundStyle(Color.accentColor.opacity(0.35))
                RuleMark(x: .value("Median", summary.median / 1000), yStart: .value("", -0.4), yEnd: .value("", 0.4))
                    .foregroundStyle(Color.accentColor).lineStyle(.init(lineWidth: 3))
                RuleMark(x: .value("P90", summary.p90 / 1000), yStart: .value("", -0.3), yEnd: .value("", 0.3))
                    .foregroundStyle(.orange).lineStyle(.init(lineWidth: 2, dash: [3, 2]))
            }
            .chartYAxis(.hidden)
            .chartYScale(domain: -1...1)
            .chartXScale(domain: (summary.min / 1000 - pad)...(summary.max / 1000 + pad))
            .chartXAxisLabel("Wh per day")
            .frame(height: 70)
            HStack {
                ForEach([("Min", summary.min), ("P25", summary.p25), ("Median", summary.median),
                         ("P75", summary.p75), ("P90", summary.p90), ("Max", summary.max)], id: \.0) { label, v in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label).font(.caption2).foregroundStyle(.secondary)
                        Text(Fmt.energy(v)).font(.callout.monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text(String(format: "Mean %@ · σ %@ · variation %.0f%%", Fmt.energy(summary.mean), Fmt.energy(summary.standardDeviation),
                        summary.mean > 0 ? summary.standardDeviation / summary.mean * 100 : 0))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A single stacked bar with labelled parts.
struct SplitRow: View {
    let items: [(String, Double, Color)]
    let total: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(items, id: \.0) { item in
                        RoundedRectangle(cornerRadius: 4).fill(item.2)
                            .frame(width: max(2, g.size.width * (total > 0 ? item.1 / total : 0) - 2))
                    }
                }
            }
            .frame(height: 18)
            ForEach(items, id: \.0) { item in
                HStack {
                    Circle().fill(item.2).frame(width: 8, height: 8)
                    Text(item.0)
                    Spacer()
                    Text(Fmt.energy(item.1)).monospacedDigit()
                    Text(String(format: "%.0f%%", total > 0 ? item.1 / total * 100 : 0))
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                }
                .font(.callout)
            }
        }
    }
}
