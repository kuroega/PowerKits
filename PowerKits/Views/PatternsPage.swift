import Charts
import SwiftUI

struct PatternsPage: View {
    let context: AnalyticsContext
    @Binding var span: Span
    @State private var appID: String?

    var body: some View {
        let a = context.analytics
        let topApps = context.query.appTotals(context.history).prefix(20)
        let app = appID.flatMap(a.index(of:))
        // Patterns need repetition: use the selected range, but at least a week.
        let hours = span == .day ? context.query.hours(in: .week) : context.hours
        let profile = a.hourProfile(hours, app: app)
        let grid = a.heatmap(hours, app: app)
        let weekdays = weekdayAverages(a.days(hours, app: app).filter(\.isComplete))
        let peak = profile.indices.max { profile[$0].foreground + profile[$0].background < profile[$1].foreground + profile[$1].background }

        Page(title: "Patterns", subtitle: context.subtitle + (span == .day ? " (patterns use the last 7 days)" : ""), span: $span) {
            HStack {
                Picker("Show", selection: $appID) {
                    Text("All apps").tag(String?.none)
                    Divider()
                    ForEach(Array(topApps)) { t in Text(t.name).tag(Optional(t.id)) }
                }
                .frame(width: 260)
                Spacer()
                if let peak {
                    Text("Peak hour: \(String(format: "%02d:00", peak)) · \(Fmt.power(profile[peak].foreground + profile[peak].background))")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            Card(title: "When the battery goes", detail: "average power, weekday × hour") {
                HeatmapChart(grid: grid).frame(height: 230)
            }

            HStack(alignment: .top, spacing: 12) {
                Card(title: "Daily rhythm", detail: "average power by hour") {
                    HourProfileChart(profile: profile).frame(height: 200)
                }
                Card(title: "By weekday", detail: "average per complete day") {
                    Chart(weekdays, id: \.name) { w in
                        BarMark(x: .value("Day", w.name), y: .value("Wh", w.average / 1000))
                            .foregroundStyle(w.weekend ? Color.purple : Color.accentColor)
                            .annotation(position: .top) {
                                if w.count > 0 { Text(String(format: "%.1f", w.average / 1000)).font(.caption2).foregroundStyle(.secondary) }
                            }
                    }
                    .chartXScale(domain: HeatmapChart.weekdays)
                    .chartYAxisLabel("Wh")
                    .frame(height: 200)
                    weekendNote(weekdays)
                }
            }
        }
    }

    private struct WeekdayAverage { let name: String; let average: Double; let count: Int; let weekend: Bool }

    private func weekdayAverages(_ days: [Analytics.Day]) -> [WeekdayAverage] {
        var sum = [Double](repeating: 0, count: 7), count = [Int](repeating: 0, count: 7)
        for d in days {
            let w = (Calendar.current.component(.weekday, from: d.day) + 5) % 7
            sum[w] += d.total; count[w] += 1
        }
        return (0..<7).map { WeekdayAverage(name: HeatmapChart.weekdays[$0], average: count[$0] > 0 ? sum[$0] / Double(count[$0]) : 0,
                                            count: count[$0], weekend: $0 >= 5) }
    }

    @ViewBuilder private func weekendNote(_ w: [WeekdayAverage]) -> some View {
        let wd = w.prefix(5).filter { $0.count > 0 }, we = w.suffix(2).filter { $0.count > 0 }
        if !wd.isEmpty, !we.isEmpty {
            let a = wd.map(\.average).reduce(0, +) / Double(wd.count)
            let b = we.map(\.average).reduce(0, +) / Double(we.count)
            Text("Weekends use \(Fmt.percentChange(a > 0 ? (b - a) / a : 0)) vs weekdays (\(Fmt.energy(b)) vs \(Fmt.energy(a)) a day).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
