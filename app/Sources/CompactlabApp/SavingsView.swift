import Charts
import CompactlabKit
import SwiftUI

/// The top of the panel: what your compaction settings save against the defaults over the last week or month, the
/// running total as a curve, and the compactions the logs show against what the defaults would have made.
struct SavingsView: View {
    let savings: Savings
    @Binding var span: Int
    @State private var picked: Date?

    private static let saved = Color(red: 0.11, green: 0.62, blue: 0.46)
    private static let savedLight = Color(red: 0.62, green: 0.88, blue: 0.80)
    private static let threshold = Color(red: 0.50, green: 0.47, blue: 0.87)
    private static let idle = Color(red: 0.81, green: 0.80, blue: 0.96)
    private static let reference = Color(red: 0.53, green: 0.53, blue: 0.50)

    private var days: [Savings.Day] { savings.last(span) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(savings.hasSettings ? L("Your settings, against the defaults") : L("You are on the default thresholds"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("Span", selection: $span) {
                    ForEach(Panel.savingsSpans, id: \.self) { n in Text(L("\(String(n)) days")).tag(n) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
            }
            if savings.hasSettings {
                headline
                savingsChart
            }
            compactionsChart
        }
    }

    // MARK: Headline

    private var headline: some View {
        let usd = days.map(\.usd).reduce(0, +)
        let minutes = days.map(\.minutes).reduce(0, +)
        let tint = usd >= 0 ? Self.saved : Color.orange
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(usd >= 0 ? L("\(Self.money(usd)) saved") : L("\(Self.money(-usd)) more"))
                    .font(.system(size: 26, weight: .semibold)).monospacedDigit().foregroundStyle(tint)
                if abs(minutes) >= 1 {
                    Text(minutes >= 0 ? L("\(Self.time(minutes)) less waiting") : L("\(Self.time(-minutes)) more waiting"))
                        .font(.callout).foregroundStyle(minutes >= 0 ? Self.saved : .orange)
                }
            }
            Text(L("\(Self.money(abs(usd) / Double(max(days.count, 1))))/day, \(Format.trimmed(abs(minutes) / Double(max(days.count, 1)), digits: 1)) min/day · replayed from your logs at list price"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Savings curve

    private var savingsChart: some View {
        var total = 0.0
        let points = days.map { d -> (Date, Double, Double) in
            total += d.usd
            return (d.date, d.usd, total)
        }
        let maxTotal = max(points.map { abs($0.2) }.max() ?? 1, 1)
        let maxDay = max(points.map { abs($0.1) }.max() ?? 1, 0.01)
        let scale = maxTotal / maxDay / 3  // daily bars in the lower third, on the curve's axis
        return VStack(alignment: .leading, spacing: 4) {
            Chart {
                ForEach(points, id: \.0) { p in
                    BarMark(x: .value("Day", p.0, unit: .day), y: .value("Saved that day", p.1 * scale))
                        .foregroundStyle(Self.savedLight)
                    LineMark(x: .value("Day", p.0, unit: .day), y: .value("Saved in all", p.2))
                        .foregroundStyle(Self.saved).interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                if let picked, let p = points.first(where: { Calendar.current.isDate($0.0, inSameDayAs: picked) }) {
                    RuleMark(x: .value("Day", p.0, unit: .day))
                        .foregroundStyle(.secondary.opacity(0.4))
                        .annotation(position: .top, alignment: .center, spacing: 2, overflowResolution: .init(x: .fit, y: .disabled)) {
                            Text(L("\(Self.day(p.0)): \(Self.money(p.1)), \(Self.money(p.2)) in all"))
                                .font(.caption2).padding(.horizontal, 4)
                                .background(.background, in: RoundedRectangle(cornerRadius: 3))
                        }
                }
            }
            .chartXSelection(value: $picked)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine()
                    AxisValueLabel { if let x = v.as(Double.self) { Text(Self.money(x, whole: true)).font(.caption2) } }
                }
                // the daily bars have their own scale: label it in that day's dollars on the right
                AxisMarks(position: .trailing, values: [maxDay / 2 * scale, maxDay * scale]) { v in
                    AxisValueLabel {
                        if let x = v.as(Double.self) { Text(Self.money(x / scale, whole: maxDay >= 10)).font(.caption2) }
                    }
                }
            }
            .chartXAxis { dateAxis }
            .frame(height: 110)
            .accessibilityLabel(L("Money saved against the defaults, day by day and in all"))
            Legend(items: [(Self.saved, L("in all, left axis")), (Self.savedLight, L("that day, right axis"))])
        }
    }

    // MARK: Compactions

    private var compactionsChart: some View {
        let observed = days.map { $0.observed + $0.observedIdle }.reduce(0, +)
        let ref = days.map(\.refCompactions).reduce(0, +)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Compactions").font(.subheadline.weight(.semibold))
                Spacer()
                Text(L("\(String(days.count)) days, \(String(observed)) compactions · about \(String(Int(ref.rounded()))) with the defaults"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(days) { d in
                    BarMark(x: .value("Day", d.date, unit: .day), y: .value("Compactions", d.observed))
                        .foregroundStyle(by: .value("Kind", L("threshold compactions")))
                    BarMark(x: .value("Day", d.date, unit: .day), y: .value("Compactions", d.observedIdle))
                        .foregroundStyle(by: .value("Kind", L("idle compactions")))
                    LineMark(x: .value("Day", d.date, unit: .day), y: .value("With the defaults", d.refCompactions))
                        .foregroundStyle(Self.reference)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .interpolationMethod(.monotone)
                }
            }
            .chartForegroundStyleScale([L("threshold compactions"): Self.threshold, L("idle compactions"): Self.idle])
            .chartLegend(.hidden)
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
            .chartXAxis { dateAxis }
            .frame(height: 90)
            .accessibilityLabel(L("Compactions per day, at the threshold and idle, and with the default thresholds"))
            Legend(items: [(Self.threshold, L("threshold compactions")), (Self.idle, L("idle compactions")), (Self.reference, L("with the defaults"))])
            if savings.hasSettings, Double(observed) > ref * 1.05, days.map(\.usd).reduce(0, +) > 0 {
                Text("More compactions than the defaults, but each comes at a smaller context and cache, so the total is cheaper.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A label every week (every other day over a week), none at the right edge where it would be cut.
    private var dateAxis: some AxisContent {
        let step = span <= 7 ? 2 : 7
        let last = days.last?.date ?? .distantFuture
        let marks = days.enumerated().filter { i, d in (days.count - 1 - i) % step == 0 && d.date < last }.map(\.element.date)
        return AxisMarks(values: marks) { _ in
            AxisValueLabel(format: .dateTime.month(.defaultDigits).day(), centered: false)
        }
    }

    // MARK: Formats

    static func money(_ x: Double, whole: Bool = false) -> String { Format.dollars(x, whole: whole) }

    static func time(_ minutes: Double) -> String {
        minutes >= 90 ? L("\(Format.trimmed(minutes / 60, digits: 1)) h") : L("\(String(Int(minutes.rounded()))) min")
    }

    static func day(_ d: Date) -> String { d.formatted(.dateTime.month(.defaultDigits).day()) }
}

private struct Legend: View {
    let items: [(Color, String)]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(items, id: \.1) { c, label in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 9, height: 9)
                    Text(label)
                }
            }
        }
        .font(.caption2).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}
