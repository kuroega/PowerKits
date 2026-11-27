import Charts
import SwiftUI

struct AppRow: Identifiable, Hashable {
    let total: AppTotal
    let share: Double
    let change: Double?
    let backgroundPower: Double     // mW
    let onScreenPower: Double?      // mW
    var id: String { total.id }

    var name: String { total.name }
    var energy: Double { total.total }
    var changeSort: Double { change ?? .infinity }
    var onScreenSort: Double { onScreenPower ?? -1 }
}

struct AppsPage: View {
    let context: AnalyticsContext
    @Binding var span: Span
    @State private var selection: AppRow.ID?
    @State private var showingDetail = false
    @State private var search = ""
    @State private var sortOrder = [KeyPathComparator(\AppRow.energy, order: .reverse)]

    var body: some View {
        let rows = makeRows()
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apps").font(.title2.bold())
                    Text("\(rows.count) apps · \(context.subtitle)").font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.tail)
                }
                Spacer()
                SpanPicker(span: $span)
            }
            Table(rows.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search) }
                    .sorted(using: sortOrder),
                  selection: $selection, sortOrder: $sortOrder) {
                TableColumn("App", value: \.name) { r in
                    Label(r.name, systemImage: r.total.symbol).help(r.id)
                }
                .width(min: 150, ideal: 200)
                TableColumn("Energy", value: \.energy) { r in Text(Fmt.energy(r.energy)).monospacedDigit() }
                    .width(80)
                TableColumn("Share", value: \.share) { r in ShareBar(fraction: r.share) }
                    .width(min: 90, ideal: 130)
                TableColumn("Change", value: \.changeSort) { r in ChangeLabel(change: r.change) }
                    .width(55)
                TableColumn("On screen", value: \.total.foreground) { r in
                    Text(Fmt.energy(r.total.foreground)).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(80)
                TableColumn("Background", value: \.total.background) { r in
                    Text(Fmt.energy(r.total.background)).monospacedDigit()
                        .foregroundStyle(r.energy > 0 && r.total.background / r.energy > 0.5 ? .orange : .secondary)
                }
                .width(80)
                TableColumn("Screen time", value: \.total.screenMinutes) { r in
                    Text(r.total.screenMinutes > 0 ? Fmt.minutes(r.total.screenMinutes) : "—").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(75)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .onChange(of: selection) { _, new in if new != nil { showingDetail = true } }
            #if DEBUG
            .task {   // screenshots: -selectApp <bundle ID>
                guard let id = UserDefaults.standard.string(forKey: "selectApp") else { return }
                try? await Task.sleep(for: .milliseconds(400))
                selection = id
            }
            #endif
            .searchable(text: $search, placement: .toolbar, prompt: "Filter apps")
        }
        .padding(20)
        .inspector(isPresented: $showingDetail) {
            Group {
                if let id = selection, let row = rows.first(where: { $0.id == id }) {
                    AppDetailView(context: context, row: row, rank: (rows.sorted { $0.energy > $1.energy }.firstIndex(of: row) ?? 0) + 1)
                } else {
                    ContentUnavailableView("Select an app", systemImage: "app.dashed",
                                           description: Text("Pick a row to see its trend, daily rhythm, efficiency and incidents."))
                }
            }
            .inspectorColumnWidth(min: 300, ideal: 360, max: 480)
        }
        .toolbar {
            ToolbarItem {
                Button { showingDetail.toggle() } label: { Label("App Details", systemImage: "sidebar.trailing") }
                    .help("Show or hide app details")
            }
        }
    }

    private func makeRows() -> [AppRow] {
        let q = context.query, a = context.analytics
        let totals = q.appTotals(context.hours)
        let grand = totals.reduce(0) { $0 + $1.total }
        let prev = a.previous(of: context.hours)
        return totals.map { t in
            let i = a.index(of: t.id)!
            let e = a.efficiency(app: i, context.hours)
            let p = prev.map { $0.reduce(0) { $0 + a.energy($1, i) } }
            return AppRow(total: t, share: grand > 0 ? t.total / grand : 0,
                          change: p.flatMap { $0 > 0 ? (t.total - $0) / $0 : nil },
                          backgroundPower: e.backgroundPower, onScreenPower: e.onScreenPower)
        }
    }
}

struct AppDetailView: View {
    let context: AnalyticsContext
    let row: AppRow
    let rank: Int

    var body: some View {
        let a = context.analytics
        let i = a.index(of: row.id)!
        let days = a.days(context.hours, app: i)
        let eff = a.efficiency(app: i, context.hours)
        let incidents = a.anomalies(in: context.hours, history: context.history).filter { $0.app == row.id }
        let hourly = context.span.bucket == .hour

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: row.total.symbol).font(.title).frame(width: 36)
                    VStack(alignment: .leading) {
                        Text(row.name).font(.title3.bold())
                        Text(row.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow { metric("Energy", Fmt.energy(row.energy)); metric("Rank", "#\(rank) · \(String(format: "%.1f%%", row.share * 100))") }
                    GridRow {
                        metric("Change", row.change.map(Fmt.percentChange) ?? "—")
                        metric("Screen time", row.total.screenMinutes > 0 ? Fmt.minutes(row.total.screenMinutes) : "—")
                    }
                    GridRow {
                        metric("Active power", eff.onScreenPower.map(Fmt.power) ?? "—")
                        metric("Background power", Fmt.power(eff.backgroundPower))
                    }
                    GridRow {
                        metric("Background share", String(format: "%.0f%%", eff.backgroundShare * 100))
                        metric("Per day", Fmt.energy(row.energy / max(1, Double(context.hours.count) / 24)))
                    }
                }

                Text(hourly ? "Hourly energy" : "Daily energy").font(.headline)
                Chart {
                    if hourly {
                        ForEach(Array(context.hours), id: \.self) { h in
                            BarMark(x: .value("Time", context.dataset.hourStart(h), unit: .hour), y: .value("mWh", a.foreground(h, i)))
                                .foregroundStyle(by: .value("Kind", "On screen"))
                            BarMark(x: .value("Time", context.dataset.hourStart(h), unit: .hour), y: .value("mWh", a.background(h, i)))
                                .foregroundStyle(by: .value("Kind", "Background"))
                        }
                    } else {
                        ForEach(days) { d in
                            BarMark(x: .value("Day", d.day, unit: .day), y: .value("mWh", d.foreground))
                                .foregroundStyle(by: .value("Kind", "On screen"))
                            BarMark(x: .value("Day", d.day, unit: .day), y: .value("mWh", d.background))
                                .foregroundStyle(by: .value("Kind", "Background"))
                        }
                    }
                }
                .chartForegroundStyleScale(["On screen": Color.blue, "Background": Color.orange])
                .chartXAxis { timeAxis(context.span.bucket) }
                .chartYAxisLabel("mWh")
                .chartLegend(position: .top, alignment: .trailing)
                .frame(height: 160)

                Text("Daily rhythm").font(.headline)
                HourProfileChart(profile: a.hourProfile(context.history, app: i))
                    .frame(height: 140)
                Text("Average power by hour of day, over all history.").font(.caption).foregroundStyle(.secondary)

                Text("Background incidents").font(.headline)
                if incidents.isEmpty {
                    Label("None in this range", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                } else {
                    ForEach(incidents.prefix(8)) { AnomalyRow(anomaly: $0, showsApp: false) }
                }
            }
            .padding(16)
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
        }
    }
}
