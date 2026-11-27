import Foundation

/// Time window shown in the dashboard, ending at the newest data.
enum Span: String, CaseIterable, Identifiable {
    case day = "24 Hours", week = "7 Days", month = "30 Days", all = "All"
    var id: Self { self }
    var hours: Int? {
        switch self {
        case .day: 24
        case .week: 24 * 7
        case .month: 24 * 30
        case .all: nil
        }
    }
    /// Chart bars: hourly for a day, daily otherwise.
    var bucket: Bucket { self == .day ? .hour : .day }
}

enum Bucket { case hour, day }

struct AppTotal: Identifiable, Hashable {
    let id: String          // bundle ID / process name
    let foreground: Double  // mWh
    let background: Double
    let screenMinutes: Double
    var total: Double { foreground + background }
    var name: String { AppNames.name(for: id) }
    var symbol: String { AppNames.symbol(for: id) }
}

struct SeriesPoint: Identifiable, Hashable {
    let start: Date
    let series: String      // app display name, or "Other"
    let energy: Double      // mWh
    var id: String { "\(start.timeIntervalSince1970)|\(series)" }
}

/// Read-only aggregations over an `ImportedDataset`.
struct EnergyQuery {
    let dataset: ImportedDataset
    var calendar = Calendar.current

    /// Hour rows inside `span`, ending at the last hour that has data.
    func hours(in span: Span) -> Range<Int> {
        let last = (dataset.coveredMinutes.lastIndex { $0 > 0 } ?? (dataset.hourCount - 1)) + 1
        guard let n = span.hours else { return 0..<last }
        return max(0, last - n)..<last
    }

    func interval(of hours: Range<Int>) -> DateInterval {
        DateInterval(start: dataset.hourStart(hours.lowerBound), end: dataset.hourStart(hours.upperBound))
    }

    /// Per-app totals over `hours`, biggest first, zero rows dropped.
    func appTotals(_ hours: Range<Int>) -> [AppTotal] {
        let n = dataset.appCount
        var fg = [Double](repeating: 0, count: n), bg = fg, scr = fg
        for h in hours {
            for a in 0..<n {
                fg[a] += Double(dataset.foreground[h * n + a])
                bg[a] += Double(dataset.background[h * n + a])
                scr[a] += Double(dataset.appScreenMinutes[h * n + a])
            }
        }
        return (0..<n)
            .map { AppTotal(id: dataset.bundleIDs[$0], foreground: fg[$0], background: bg[$0], screenMinutes: scr[$0]) }
            .filter { $0.total > 0 }
            .sorted { $0.total > $1.total }
    }

    /// Stacked series: the `top` apps by name, everything else as "Other".
    func series(_ hours: Range<Int>, bucket: Bucket, top: [String]) -> [SeriesPoint] {
        let n = dataset.appCount
        let topIndex = Dictionary(uniqueKeysWithValues: top.compactMap { id in
            dataset.bundleIDs.firstIndex(of: id).map { ($0, AppNames.name(for: id)) }
        })
        var sums: [Date: [String: Double]] = [:]
        for h in hours {
            let start = dataset.hourStart(h)
            let key = bucket == .hour ? start : calendar.startOfDay(for: start)
            for a in 0..<n {
                let e = Double(dataset.foreground[h * n + a] + dataset.background[h * n + a])
                guard e > 0 else { continue }
                sums[key, default: [:]][topIndex[a] ?? "Other", default: 0] += e
            }
        }
        let order = top.map(AppNames.name(for:)) + ["Other"]
        return sums.keys.sorted().flatMap { date in
            order.compactMap { s in sums[date]?[s].map { SeriesPoint(start: date, series: s, energy: $0) } }
        }
    }

    /// Screen-on minutes and covered minutes over `hours`.
    func screenTime(_ hours: Range<Int>) -> (screen: Double, covered: Double) {
        hours.reduce((0, 0)) { ($0.0 + Double(dataset.screenMinutes[$1]), $0.1 + Double(dataset.coveredMinutes[$1])) }
    }
}

enum Fmt {
    /// mWh -> "1.23 Wh" / "450 mWh".
    static func energy(_ mWh: Double) -> String {
        mWh >= 1000 ? String(format: "%.2f Wh", mWh / 1000) : String(format: "%.0f mWh", mWh)
    }

    static func days(_ seconds: TimeInterval) -> String {
        let d = seconds / 86_400
        if d < 1 { return "\(Int((seconds / 3600).rounded())) hours" }
        return d.rounded() == 1 ? "1 day" : "\(Int(d.rounded())) days"
    }

    static func minutes(_ m: Double) -> String {
        let total = Int(m.rounded())
        return total >= 60 ? "\(total / 60)h \(total % 60)m" : "\(total)m"
    }
}
