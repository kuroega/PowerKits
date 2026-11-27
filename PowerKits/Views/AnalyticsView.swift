import SwiftUI

/// Sidebar of analysis pages over the collected iPhone history.
struct AnalyticsView: View {
    let dataset: ImportedDataset
    @AppStorage("pk.page") private var page: AnalyticsPage = .overview
    @AppStorage("pk.span") private var span: Span = .week

    var body: some View {
        NavigationSplitView {
            List(AnalyticsPage.allCases, selection: Binding(get: { page }, set: { if let p = $0 { page = p } })) { p in
                Label(p.rawValue, systemImage: p.symbol).tag(p)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            let context = AnalyticsContext(dataset: dataset, span: span)
            switch page {
            case .overview: OverviewPage(context: context, span: $span)
            case .apps: AppsPage(context: context, span: $span)
            case .patterns: PatternsPage(context: context, span: $span)
            case .trends: TrendsPage(context: context, span: $span)
            case .insights: InsightsPage(context: context, span: $span)
            }
        }
    }
}

enum AnalyticsPage: String, CaseIterable, Identifiable {
    case overview = "Overview", apps = "Apps", patterns = "Patterns", trends = "Trends", insights = "Insights"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .apps: "square.grid.2x2"
        case .patterns: "calendar.day.timeline.left"
        case .trends: "chart.line.uptrend.xyaxis"
        case .insights: "lightbulb.max"
        }
    }
}

/// What every page needs: the data, the selected window, and helpers.
struct AnalyticsContext {
    let dataset: ImportedDataset
    let span: Span
    let query: EnergyQuery
    let analytics: Analytics
    let hours: Range<Int>
    let history: Range<Int>

    init(dataset: ImportedDataset, span: Span) {
        self.dataset = dataset
        self.span = span
        query = EnergyQuery(dataset: dataset)
        analytics = Analytics(dataset: dataset)
        hours = query.hours(in: span)
        history = query.hours(in: .all)
    }

    var interval: DateInterval { query.interval(of: hours) }
    var subtitle: String {
        "\(interval.start.formatted(date: .abbreviated, time: .omitted)) – \(interval.end.formatted(date: .abbreviated, time: .shortened)) · \(Fmt.days(interval.duration))"
    }
    var capacityMWh: Double {
        let wh = UserDefaults.standard.object(forKey: Preferences.capacityKey) as? Double ?? Preferences.defaultCapacityWh
        return max(1, wh) * 1000
    }
}
