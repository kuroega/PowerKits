import Charts
import SwiftUI

struct InsightsPage: View {
    let context: AnalyticsContext
    @Binding var span: Span
    @AppStorage(Preferences.capacityKey) private var capacityWh = Preferences.defaultCapacityWh

    var body: some View {
        let a = context.analytics, hours = context.hours
        let anomalies = a.anomalies(in: hours, history: context.history)
        let nights = a.nights(span == .day ? context.query.hours(in: .week) : hours)
        let nightSummary = Analytics.summary(nights.map(\.averagePower))
        let model = a.screenModel(context.history)
        let samples = a.screenSamples(context.history)
        let capacity = capacityWh * 1000
        let backgroundHeavy = context.query.appTotals(hours)
            .filter { $0.total >= 100 && $0.background / $0.total >= 0.6 && !$0.id.hasPrefix("powerkits.") }
            .prefix(6)

        Page(title: "Insights", subtitle: context.subtitle, span: $span) {
            HStack(spacing: 12) {
                Stat(title: "Background incidents", value: "\(anomalies.count)",
                     detail: anomalies.isEmpty ? "nothing unusual" : "\(Fmt.energy(anomalies.reduce(0) { $0 + $1.excess })) above normal",
                     tint: anomalies.isEmpty ? .green : .orange)
                Stat(title: "Overnight drain", value: nightSummary.map { Fmt.power($0.median) } ?? "—",
                     detail: nightSummary.map { "median night · \(Int(($0.median * 6 / capacity * 100).rounded()))% per 00–06" } ?? "no full nights",
                     help: "Average power between 00:00 and 06:00, median over nights in this range.")
                Stat(title: "Screen-off power", value: model.map { Fmt.power($0.idlePower) } ?? "—",
                     detail: model.map { "standby ≈ \(Fmt.hoursDuration(capacity / max($0.idlePower, 1)))" } ?? "")
                Stat(title: "Screen-on cost", value: model.map { "+" + Fmt.power($0.screenOnExtra) } ?? "—",
                     detail: model.map { String(format: "per screen hour · R² %.2f", $0.r2) } ?? "")
            }

            Card(title: "Background incidents", detail: "drain far above the app's usual level for that hour (median + 6 × MAD)") {
                if anomalies.isEmpty {
                    Label("No unusual background drain in this range.", systemImage: "checkmark.seal").foregroundStyle(.secondary)
                } else {
                    DumbbellChart(rows: anomalies.prefix(10).map {
                        DumbbellChart.Row(id: $0.id,
                                          label: "\($0.name) · \($0.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour()))",
                                          before: $0.expected, after: $0.energy,
                                          note: "+\(Fmt.energy($0.excess)) · \(String(format: "%.0f×", $0.peakRatio))")
                    }, beforeLabel: "Usual background drain for those hours", afterLabel: "Actual", scale: 1, unit: "mWh")
                }
            }

            HStack(alignment: .top, spacing: 12) {
                Card(title: "Overnight drain", detail: "average power 00:00–06:00") {
                    if nights.isEmpty {
                        Text("No complete nights in this range.").foregroundStyle(.secondary)
                    } else {
                        Chart {
                            ForEach(nights) { n in
                                BarMark(x: .value("Night", n.date, unit: .day), y: .value("mW", n.averagePower))
                                    .foregroundStyle(Color.indigo.gradient)
                            }
                            if let s = nightSummary {
                                RuleMark(y: .value("Median", s.median)).foregroundStyle(.secondary)
                                    .lineStyle(.init(lineWidth: 1, dash: [3, 2]))
                            }
                        }
                        .chartXAxis { timeAxis(.day) }
                        .chartYAxisLabel("mW")
                        .frame(height: 160)
                        Text("Who uses it overnight").font(.subheadline.weight(.semibold)).padding(.top, 4)
                        DonutChart(slices: DonutChart.slices(from: a.overnightApps(hours).map { ($0.id, $0.energy) }),
                                   centerTitle: "00–06 total", stacked: true)
                    }
                }

                Card(title: "What the screen costs", detail: "each dot is one hour of all history") {
                    if let model {
                        Chart {
                            ForEach(Array(samples.enumerated()), id: \.offset) { _, s in
                                PointMark(x: .value("Screen minutes", s.minutes), y: .value("mWh", s.energy))
                                    .symbolSize(10).foregroundStyle(Color.accentColor.opacity(0.35))
                            }
                            ForEach([0.0, 60.0], id: \.self) { x in
                                LineMark(x: .value("Screen minutes", x), y: .value("mWh", model.idlePower + model.screenOnExtra * x / 60),
                                         series: .value("S", "fit"))
                                    .foregroundStyle(.orange).lineStyle(.init(lineWidth: 2))
                            }
                        }
                        .chartXScale(domain: 0...60)
                        .chartXAxisLabel("screen-on minutes in the hour")
                        .chartYAxisLabel("mWh")
                        .frame(height: 200)
                        Text("Energy ≈ \(Fmt.power(model.idlePower)) + \(Fmt.power(model.screenOnExtra)) × screen-on fraction (R² \(String(format: "%.2f", model.r2)), \(model.samples) hours). Continuous screen-on use would last about \(Fmt.hoursDuration(capacity / max(model.screenOnPower, 1))); screen off, about \(Fmt.hoursDuration(capacity / max(model.idlePower, 1))).")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Needs at least a day of history.").foregroundStyle(.secondary)
                    }
                }
            }

            Card(title: "Mostly-background apps", detail: "60%+ of their energy used off screen") {
                if backgroundHeavy.isEmpty {
                    Text("None in this range.").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(backgroundHeavy)) { t in
                        let eff = a.efficiency(app: a.index(of: t.id)!, hours)
                        HStack {
                            Label(t.name, systemImage: t.symbol)
                            Spacer()
                            Text("\(Fmt.energy(t.background)) background").monospacedDigit()
                            Text("· avg \(Fmt.power(eff.backgroundPower))").monospacedDigit().foregroundStyle(.secondary)
                            Text(String(format: "%.0f%%", t.background / t.total * 100)).monospacedDigit().foregroundStyle(.orange)
                                .frame(width: 44, alignment: .trailing)
                        }
                        .font(.callout)
                    }
                }
            }
        }
    }
}

struct AnomalyRow: View {
    let anomaly: Analytics.Anomaly
    let showsApp: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                if showsApp {
                    Label(anomaly.name, systemImage: AppNames.symbol(for: anomaly.app)).font(.callout.weight(.semibold))
                }
                Text("\(anomaly.start.formatted(.dateTime.weekday(.abbreviated).month().day().hour().minute()))–\(anomaly.end.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("+\(Fmt.energy(anomaly.excess))").monospacedDigit().font(.callout.weight(.semibold))
                Text(String(format: "peak %.0f× normal", anomaly.peakRatio)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
