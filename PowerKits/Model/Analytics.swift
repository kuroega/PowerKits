import Foundation

/// Statistical analyses over an `ImportedDataset`. Pure and synchronous; energies are mWh,
/// and an hour's energy in mWh equals its average power in mW.
struct Analytics {
    let dataset: ImportedDataset
    var calendar = Calendar.current

    private var n: Int { dataset.appCount }

    // MARK: Basic accessors

    func index(of id: String) -> Int? { dataset.bundleIDs.firstIndex(of: id) }
    func isCovered(_ h: Int) -> Bool { dataset.coveredMinutes[h] > 0 }

    func foreground(_ h: Int, _ app: Int?) -> Double {
        guard let app else { return (0..<n).reduce(0) { $0 + Double(dataset.foreground[h * n + $1]) } }
        return Double(dataset.foreground[h * n + app])
    }

    func background(_ h: Int, _ app: Int?) -> Double {
        guard let app else { return (0..<n).reduce(0) { $0 + Double(dataset.background[h * n + $1]) } }
        return Double(dataset.background[h * n + app])
    }

    func energy(_ h: Int, _ app: Int?) -> Double { foreground(h, app) + background(h, app) }

    func screenMinutes(_ h: Int, _ app: Int?) -> Double {
        guard let app else { return Double(dataset.screenMinutes[h]) }
        return Double(dataset.appScreenMinutes[h * n + app])
    }

    /// Local hour of day (0…23) of row `h`.
    func localHour(_ h: Int) -> Int { calendar.component(.hour, from: dataset.hourStart(h)) }

    /// Weekday of row `h`, Monday = 0 … Sunday = 6.
    func weekdayIndex(_ h: Int) -> Int { (calendar.component(.weekday, from: dataset.hourStart(h)) + 5) % 7 }

    // MARK: Daily series

    struct Day: Identifiable, Hashable {
        let day: Date
        var foreground = 0.0
        var background = 0.0
        var screenMinutes = 0.0
        var coveredHours = 0
        var total: Double { foreground + background }
        var isComplete: Bool { coveredHours >= 20 }
        var id: Date { day }
    }

    /// Per local calendar day; `app` nil means all apps.
    func days(_ hours: Range<Int>, app: Int? = nil) -> [Day] {
        var byDay: [Date: Day] = [:]
        for h in hours {
            let key = calendar.startOfDay(for: dataset.hourStart(h))
            var d = byDay[key] ?? Day(day: key)
            if isCovered(h) {
                d.coveredHours += 1
                d.foreground += foreground(h, app)
                d.background += background(h, app)
                d.screenMinutes += screenMinutes(h, app)
            }
            byDay[key] = d
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    // MARK: Patterns

    /// Average power (mW) for each local hour of day over covered hours.
    func hourProfile(_ hours: Range<Int>, app: Int? = nil) -> [(foreground: Double, background: Double)] {
        var fg = [Double](repeating: 0, count: 24), bg = fg, count = fg
        for h in hours where isCovered(h) {
            let l = localHour(h)
            fg[l] += foreground(h, app); bg[l] += background(h, app); count[l] += 1
        }
        return (0..<24).map { count[$0] > 0 ? (fg[$0] / count[$0], bg[$0] / count[$0]) : (0, 0) }
    }

    /// Average power (mW) per weekday (Mon…Sun) × local hour, nil where there's no data.
    func heatmap(_ hours: Range<Int>, app: Int? = nil) -> [[Double?]] {
        var sum = [[Double]](repeating: .init(repeating: 0, count: 24), count: 7)
        var count = sum
        for h in hours where isCovered(h) {
            let w = weekdayIndex(h), l = localHour(h)
            sum[w][l] += energy(h, app); count[w][l] += 1
        }
        return (0..<7).map { w in (0..<24).map { l in count[w][l] > 0 ? sum[w][l] / count[w][l] : nil } }
    }

    // MARK: Period comparison

    /// The same number of hours immediately before `hours`, if the data reaches back that far.
    func previous(of hours: Range<Int>) -> Range<Int>? {
        let len = hours.count
        guard hours.lowerBound - len >= 0, len > 0 else { return nil }
        return (hours.lowerBound - len)..<hours.lowerBound
    }

    struct Mover: Identifiable, Hashable {
        let id: String
        let current: Double
        let previous: Double
        var delta: Double { current - previous }
        /// Relative change; nil when the app wasn't used before.
        var change: Double? { previous > 0 ? delta / previous : nil }
        var name: String { AppNames.name(for: id) }
    }

    /// Per-app change between two periods, biggest absolute change first.
    func movers(current: Range<Int>, previous: Range<Int>, minimum: Double = 50) -> [Mover] {
        (0..<n).compactMap { a in
            let c = current.reduce(0) { $0 + energy($1, a) }
            let p = previous.reduce(0) { $0 + energy($1, a) }
            guard max(c, p) >= minimum else { return nil }
            return Mover(id: dataset.bundleIDs[a], current: c, previous: p)
        }
        .sorted { abs($0.delta) > abs($1.delta) }
    }

    // MARK: Anomalies

    struct Anomaly: Identifiable, Hashable {
        let app: String
        let start: Date
        let end: Date
        /// Background energy during the incident, and what's typical for those hours.
        let energy: Double
        let expected: Double
        let peakRatio: Double
        var excess: Double { energy - expected }
        var name: String { AppNames.name(for: app) }
        var id: String { "\(app)|\(start.timeIntervalSince1970)" }
    }

    /// Background drain far above the app's usual level for that hour of day.
    ///
    /// For each app and local hour, the baseline is the median background power over all of
    /// `history`, with spread measured by the median absolute deviation (MAD). An hour is flagged
    /// when it exceeds `median + 6 × 1.4826 × MAD` (and at least 3× the median and 30 mWh more).
    /// Consecutive flagged hours are merged into one incident.
    func anomalies(in hours: Range<Int>, history: Range<Int>, minSamples: Int = 5) -> [Anomaly] {
        let covered = history.filter(isCovered)
        var out: [Anomaly] = []
        for a in 0..<n {
            var baseline = [[Double]](repeating: [], count: 24)
            for h in covered { baseline[localHour(h)].append(background(h, a)) }
            let stats: [(median: Double, threshold: Double)?] = baseline.map { v in
                guard v.count >= minSamples else { return nil }
                let med = Self.median(v)
                let mad = Self.median(v.map { abs($0 - med) })
                return (med, max(med + 6 * 1.4826 * mad, max(3 * med, med + 30)))
            }
            var run: (start: Int, end: Int, energy: Double, expected: Double, peak: Double)?
            func flush() {
                if let r = run {
                    out.append(Anomaly(app: dataset.bundleIDs[a], start: dataset.hourStart(r.start),
                                       end: dataset.hourStart(r.end + 1), energy: r.energy,
                                       expected: r.expected, peakRatio: r.peak))
                }
                run = nil
            }
            for h in hours {
                guard isCovered(h), let s = stats[localHour(h)] else { flush(); continue }
                let x = background(h, a)
                if x > s.threshold {
                    let ratio = x / max(s.median, 1)
                    if var r = run, r.end == h - 1 {
                        r.end = h; r.energy += x; r.expected += s.median; r.peak = max(r.peak, ratio); run = r
                    } else {
                        flush(); run = (h, h, x, s.median, ratio)
                    }
                } else {
                    flush()
                }
            }
            flush()
        }
        return out.sorted { $0.excess > $1.excess }
    }

    // MARK: Overnight drain

    struct Night: Identifiable, Hashable {
        let date: Date              // the morning the night ends on
        let averagePower: Double    // mW over 00:00–06:00
        let topApp: String?
        let topAppEnergy: Double
        var id: Date { date }
    }

    /// Fully covered 00:00–06:00 local windows inside `hours`.
    func nights(_ hours: Range<Int>) -> [Night] {
        var out: [Night] = []
        var h = hours.lowerBound
        while h < hours.upperBound {
            guard localHour(h) == 0, h + 6 <= hours.upperBound else { h += 1; continue }
            let window = h..<(h + 6)
            if window.allSatisfy(isCovered) {
                let total = window.reduce(0) { $0 + energy($1, nil) }
                let perApp = (0..<n).map { a in window.reduce(0) { $0 + energy($1, a) } }
                let top = perApp.indices.max { perApp[$0] < perApp[$1] }
                out.append(Night(date: dataset.hourStart(h), averagePower: total / 6,
                                 topApp: top.map { dataset.bundleIDs[$0] }, topAppEnergy: top.map { perApp[$0] } ?? 0))
            }
            h += 6
        }
        return out
    }

    /// Apps by energy used between 00:00 and 06:00.
    func overnightApps(_ hours: Range<Int>) -> [(id: String, energy: Double)] {
        let night = hours.filter { isCovered($0) && localHour($0) < 6 }
        return (0..<n).map { a in (dataset.bundleIDs[a], night.reduce(0) { $0 + energy($1, a) }) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
    }

    // MARK: Screen cost model

    struct ScreenModel: Hashable {
        /// Power with the screen off (mW): the regression intercept.
        let idlePower: Double
        /// Extra power while the screen is on (mW): slope per minute × 60.
        let screenOnExtra: Double
        let r2: Double
        let samples: Int
        var screenOnPower: Double { idlePower + screenOnExtra }
    }

    /// Least-squares fit of hourly energy against screen-on minutes.
    func screenModel(_ hours: Range<Int>) -> ScreenModel? {
        let hs = hours.filter(isCovered)
        guard hs.count >= 24 else { return nil }
        let fit = Self.linearFit(xs: hs.map { screenMinutes($0, nil) }, ys: hs.map { energy($0, nil) })
        guard let fit else { return nil }
        return ScreenModel(idlePower: max(0, fit.intercept), screenOnExtra: max(0, fit.slope * 60), r2: fit.r2, samples: hs.count)
    }

    /// (screen minutes, energy) per covered hour, for scatter plots.
    func screenSamples(_ hours: Range<Int>) -> [(minutes: Double, energy: Double)] {
        hours.filter(isCovered).map { (screenMinutes($0, nil), energy($0, nil)) }
    }

    // MARK: Per-app efficiency

    struct Efficiency: Hashable {
        /// Average power while the app is on screen (mW), nil without screen time.
        let onScreenPower: Double?
        /// Average background power over the period (mW).
        let backgroundPower: Double
        /// Share of the app's energy spent in the background.
        let backgroundShare: Double
    }

    func efficiency(app: Int, _ hours: Range<Int>) -> Efficiency {
        let covered = hours.filter(isCovered)
        let fg = covered.reduce(0) { $0 + foreground($1, app) }
        let bg = covered.reduce(0) { $0 + background($1, app) }
        let scr = covered.reduce(0) { $0 + screenMinutes($1, app) }
        return Efficiency(onScreenPower: scr >= 1 ? fg / (scr / 60) : nil,
                          backgroundPower: covered.isEmpty ? 0 : bg / Double(covered.count),
                          backgroundShare: fg + bg > 0 ? bg / (fg + bg) : 0)
    }

    // MARK: Export

    /// Hourly rows for every app with energy: hour start (ISO 8601 UTC), bundle ID, name,
    /// on-screen mWh, background mWh, screen minutes.
    func csv(_ hours: Range<Int>) -> String {
        let iso = ISO8601DateFormatter()
        var lines = ["hour_start_utc,bundle_id,app,on_screen_mwh,background_mwh,screen_minutes"]
        for h in hours where isCovered(h) {
            let t = iso.string(from: dataset.hourStart(h))
            for a in 0..<n {
                let f = foreground(h, a), b = background(h, a)
                guard f + b > 0 else { continue }
                lines.append([t, Self.csvField(dataset.bundleIDs[a]), Self.csvField(AppNames.name(for: dataset.bundleIDs[a])),
                              String(format: "%.3f", f), String(format: "%.3f", b),
                              String(format: "%.1f", screenMinutes(h, a))].joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func csvField(_ s: String) -> String {
        s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" : s
    }

    // MARK: Statistics helpers

    struct Summary: Hashable {
        let count: Int
        let mean: Double
        let min: Double
        let p25: Double
        let median: Double
        let p75: Double
        let p90: Double
        let max: Double
        let standardDeviation: Double
    }

    static func summary(_ values: [Double]) -> Summary? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mean = s.reduce(0, +) / Double(s.count)
        let variance = s.count > 1 ? s.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(s.count - 1) : 0
        return Summary(count: s.count, mean: mean, min: s.first!, p25: percentile(s, 0.25), median: percentile(s, 0.5),
                       p75: percentile(s, 0.75), p90: percentile(s, 0.9), max: s.last!, standardDeviation: variance.squareRoot())
    }

    /// Linear-interpolated percentile of already sorted values.
    static func percentile(_ sorted: [Double], _ q: Double) -> Double {
        guard sorted.count > 1 else { return sorted.first ?? 0 }
        let pos = q * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down)), hi = Swift.min(lo + 1, sorted.count - 1)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - Double(lo))
    }

    static func median(_ values: [Double]) -> Double { percentile(values.sorted(), 0.5) }

    /// Trailing moving average; the first `window - 1` points average what's available.
    static func movingAverage(_ values: [Double], window: Int) -> [Double] {
        var out: [Double] = []
        var sum = 0.0
        for (i, v) in values.enumerated() {
            sum += v
            if i >= window { sum -= values[i - window] }
            out.append(sum / Double(Swift.min(i + 1, window)))
        }
        return out
    }

    /// Ordinary least squares y = intercept + slope·x, with R².
    static func linearFit(xs: [Double], ys: [Double]) -> (slope: Double, intercept: Double, r2: Double)? {
        let count = Double(xs.count)
        guard xs.count == ys.count, xs.count >= 2 else { return nil }
        let mx = xs.reduce(0, +) / count, my = ys.reduce(0, +) / count
        var sxx = 0.0, sxy = 0.0, syy = 0.0
        for (x, y) in zip(xs, ys) { sxx += (x - mx) * (x - mx); sxy += (x - mx) * (y - my); syy += (y - my) * (y - my) }
        guard sxx > 0 else { return nil }
        let slope = sxy / sxx
        return (slope, my - slope * mx, syy > 0 ? (sxy * sxy) / (sxx * syy) : 1)
    }
}
