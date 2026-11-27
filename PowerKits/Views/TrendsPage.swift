import Charts
import SwiftUI

struct TrendsPage: View {
    let context: AnalyticsContext
    @Binding var span: Span

    var body: some View {
        let a = context.analytics
        // Trends need several days: the 24-hour range uses the last week.
        let hours = span == .day ? context.query.hours(in: .week) : context.hours
        let days = a.days(hours).filter(\.isComplete)
        let values = days.map(\.total)
        let ma = Analytics.movingAverage(values, window: 7)
        let fit = Analytics.linearFit(xs: values.indices.map(Double.init), ys: values)
        let summary = Analytics.summary(values)
        let prev = a.previous(of: hours)
        let movers = prev.map { a.movers(current: hours, previous: $0) } ?? []
        let current = hours.reduce(0) { $0 + a.energy($1, nil) }
        let previous = prev.map { $0.reduce(0) { $0 + a.energy($1, nil) } }

        Page(title: "Trends", subtitle: context.subtitle + (span == .day ? " (trends use the last 7 days)" : ""), span: $span) {
            HStack(spacing: 12) {
                Stat(title: "Trend", value: fit.map { Fmt.signedEnergy($0.slope * 7) + "/day per week" } ?? "—",
                     detail: fit.map { String(format: "linear fit · R² %.2f", $0.r2) } ?? "needs 2+ complete days",
                     tint: fit.map { $0.slope > 0 ? .orange : .green },
                     help: "Least-squares slope of daily energy, scaled to a week. R² shows how well a straight line explains the variation.")
                Stat(title: "Daily average", value: summary.map { Fmt.energy($0.mean) } ?? "—",
                     detail: summary.map { "σ \(Fmt.energy($0.standardDeviation)) · \($0.count) days" } ?? "")
                Stat(title: "This period", value: Fmt.energy(current),
                     detail: previous.map { "previous \(Fmt.energy($0))" } ?? "no earlier data to compare")
                Stat(title: "Change", value: previous.flatMap { $0 > 0 ? Fmt.percentChange((current - $0) / $0) : nil } ?? "—",
                     detail: "vs the \(Fmt.days(TimeInterval(hours.count) * 3600)) before",
                     tint: previous.map { current > $0 ? .orange : .green })
            }

            Card(title: "Daily energy", detail: "bars: each day · line: 7-day moving average · dashed: linear trend") {
                if days.count < 2 {
                    Text("Not enough complete days in this range.").foregroundStyle(.secondary)
                } else {
                    Chart {
                        ForEach(days) { d in
                            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Wh", d.total / 1000))
                                .foregroundStyle(Color.accentColor.opacity(0.35))
                        }
                        ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                            LineMark(x: .value("Day", d.day, unit: .day), y: .value("Wh", ma[i] / 1000), series: .value("S", "avg"))
                                .foregroundStyle(Color.accentColor).lineStyle(.init(lineWidth: 2.5)).interpolationMethod(.monotone)
                        }
                        if let fit {
                            ForEach([0, days.count - 1], id: \.self) { i in
                                LineMark(x: .value("Day", days[i].day, unit: .day), y: .value("Wh", (fit.intercept + fit.slope * Double(i)) / 1000),
                                         series: .value("S", "trend"))
                                    .foregroundStyle(.orange).lineStyle(.init(lineWidth: 1.5, dash: [5, 3]))
                            }
                        }
                        if let summary {
                            RuleMark(y: .value("Median", summary.median / 1000))
                                .foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1, dash: [2, 2]))
                                .annotation(position: .top, alignment: .leading) { Text("median").font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                    .chartXAxis { timeAxis(.day) }
                    .chartYAxisLabel("Wh")
                    .frame(height: 230)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                Card(title: "On screen vs background", detail: "share of each day") {
                    Chart {
                        ForEach(days) { d in
                            AreaMark(x: .value("Day", d.day, unit: .day), y: .value("Share", d.total > 0 ? d.foreground / d.total : 0))
                                .foregroundStyle(by: .value("Kind", "On screen"))
                            AreaMark(x: .value("Day", d.day, unit: .day), y: .value("Share", d.total > 0 ? d.background / d.total : 0))
                                .foregroundStyle(by: .value("Kind", "Background"))
                        }
                    }
                    .chartForegroundStyleScale(["On screen": Color.blue.opacity(0.7), "Background": Color.orange.opacity(0.7)])
                    .chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.Percent()) }
                    .chartXAxis { timeAxis(.day) }
                    .chartLegend(position: .top, alignment: .trailing)
                    .frame(height: 200)
                }
            }

            Card(title: "Biggest movers", detail: prev == nil ? nil : "energy per app, previous period → this period") {
                if movers.isEmpty {
                    Text(prev == nil ? "The history doesn't reach back a full period before this one yet."
                                     : "No notable changes.").foregroundStyle(.secondary)
                } else {
                    DumbbellChart(rows: movers.prefix(10).map {
                        DumbbellChart.Row(id: $0.id, label: $0.name, before: $0.previous, after: $0.current)
                    })
                }
            }
        }
    }
}

extension Fmt {
    static func signedEnergy(_ mWh: Double) -> String {
        (mWh >= 0 ? "+" : "−") + energy(abs(mWh))
    }
}
