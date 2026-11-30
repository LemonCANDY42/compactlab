import Foundation

/// What the compaction settings in force do against the harness defaults, from the last calibration's replay of
/// your logs, and the compactions the logs show: the panel's headline and its two charts.
public struct Savings: Sendable, Equatable {
    public struct Day: Sendable, Equatable, Identifiable {
        public var date: Date
        /// Saved that day against the defaults (positive = cheaper / faster).
        public var usd: Double
        public var minutes: Double
        /// Threshold and idle compactions the logs show.
        public var observed: Int
        public var observedIdle: Int
        /// Compactions the replay makes with the defaults (threshold and idle together).
        public var refCompactions: Double
        public var id: Date { date }
    }

    /// Per day over the calibration's data (positive = saved). Zero while every default is in force.
    public var usdPerDay: Double
    public var minutesPerDay: Double
    /// A setting other than the default is in force for at least one model with sessions.
    public var hasSettings: Bool
    /// Every local date from the first to the last with turns, oldest first; dates without turns are zero.
    public var days: [Day]

    /// The last `n` days of the data.
    public func last(_ n: Int) -> [Day] { Array(days.suffix(n)) }
}

extension Panel {
    /// Days the panel's charts span, short and long.
    public static let savingsSpans = [7, 30]

    /// Sums every group's difference against its default, and spreads the daily series over a continuous run of
    /// dates. Nil from an engine that keeps no daily series (before 0.2.1) or the result has no group.
    public static func savings(_ r: ResultSummary) -> Savings? {
        let groups = r.groups.filter { $0.daily != nil }
        guard !groups.isEmpty else { return nil }
        var byDate: [String: Savings.Day] = [:]
        for g in groups {
            for d in g.daily ?? [] {
                guard let date = dayFormatter.date(from: d.date) else { continue }
                var x = byDate[d.date] ?? .init(date: date, usd: 0, minutes: 0, observed: 0, observedIdle: 0, refCompactions: 0)
                x.usd -= d.usd
                x.minutes -= d.min
                x.observed += d.observed
                x.observedIdle += d.observedIdle
                x.refCompactions += d.refCompactions
                byDate[d.date] = x
            }
        }
        let sorted = byDate.values.sorted { $0.date < $1.date }
        var days: [Savings.Day] = []
        if let first = sorted.first?.date, let last = sorted.last?.date {
            var at = first
            while at <= last {
                let key = dayFormatter.string(from: at)
                days.append(byDate[key] ?? .init(date: at, usd: 0, minutes: 0, observed: 0, observedIdle: 0, refCompactions: 0))
                guard let next = Calendar.current.date(byAdding: .day, value: 1, to: at) else { break }
                at = next
            }
        }
        let cvd = groups.compactMap(\.currentVsDefault)
        return Savings(
            usdPerDay: -cvd.compactMap(\.usdPerDay).reduce(0, +),
            minutesPerDay: -cvd.compactMap(\.minPerDay).reduce(0, +),
            hasSettings: !cvd.isEmpty,
            days: days)
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

extension Panel {
    /// The text beside the menu bar gauge: "78%", "$50/day", or nothing (also when there is nothing to show).
    public static func menuBarText(_ choice: MenuBarText, icon: IconState, savings: Savings?) -> String? {
        switch choice {
        case .none: return nil
        case .percent: return icon.fraction.map { "\(Int(($0 * 100).rounded()))%" }
        case .savings:
            guard let s = savings, s.hasSettings, abs(s.usdPerDay) >= 0.5 else { return nil }
            let amount = Format.dollars(abs(s.usdPerDay), whole: true)
            return s.usdPerDay >= 0 ? L("−\(amount)/day") : L("+\(amount)/day")
        }
    }
}
