import Foundation
import Testing

@testable import CompactlabKit

struct SavingsTests {
    func result() throws -> ResultSummary {
        guard case .result(let r) = try EngineAPI.decode(Fixture.data("result")) else { throw CancellationError() }
        return r
    }

    func day(_ date: String, usd: Double, min: Double = 0, observed: Int = 0, idle: Int = 0, ref: Double = 0) -> Day {
        Day(date: date, usd: usd, min: min, compactions: 0, refCompactions: ref, observed: observed, observedIdle: idle)
    }

    @Test func fixtureCarriesTheDailySeries() throws {
        let r = try result()
        #expect(r.groups.allSatisfy { $0.daily?.isEmpty == false })
        let s = try #require(Panel.savings(r))
        #expect(!s.hasSettings && s.usdPerDay == 0)  // the fixture runs on the defaults
        #expect(s.days.map(\.observed).reduce(0, +) > 0)
    }

    @Test func sumsGroupsFlipsTheSignAndFillsMissingDates() throws {
        var r = try result()
        var a = r.groups[0], b = r.groups[1]
        a.currentVsDefault = Impact(usdPerDay: -30, minPerDay: -2)
        a.daily = [day("2026-11-01", usd: -40, min: -3, observed: 2, ref: 1.5), day("2026-11-04", usd: -20, observed: 1)]
        b.currentVsDefault = Impact(usdPerDay: -5, minPerDay: 0.5)
        b.daily = [day("2026-11-01", usd: -10, idle: 3, ref: 2)]
        r.groups = [a, b]
        let s = try #require(Panel.savings(r))
        #expect(s.hasSettings)
        #expect(s.usdPerDay == 35 && s.minutesPerDay == 1.5)
        #expect(s.days.count == 4)  // Nov 1 to 4, the two dates without turns as zero
        #expect(s.days[0].usd == 50 && s.days[0].minutes == 3 && s.days[0].observed == 2 && s.days[0].observedIdle == 3)
        #expect(s.days[0].refCompactions == 3.5)
        #expect(s.days[1].usd == 0 && s.days[2].usd == 0 && s.days[3].usd == 20)
        #expect(s.last(2).map(\.usd) == [0, 20])
    }

    @Test func olderEngineHasNoSavings() throws {
        var r = try result()
        r.groups = r.groups.map { var g = $0; g.daily = nil; return g }
        #expect(Panel.savings(r) == nil)
    }

    @Test func menuBarText() {
        let saving = Savings(usdPerDay: 49.7, minutesPerDay: 4.5, hasSettings: true, days: [])
        let costing = Savings(usdPerDay: -3.2, minutesPerDay: 0, hasSettings: true, days: [])
        let defaults = Savings(usdPerDay: 0, minutesPerDay: 0, hasSettings: false, days: [])
        let icon = IconState.active(fraction: 0.776)
        #expect(Panel.menuBarText(.none, icon: icon, savings: saving) == nil)
        #expect(Panel.menuBarText(.percent, icon: icon, savings: saving) == "78%")
        #expect(Panel.menuBarText(.percent, icon: .idle, savings: saving) == nil)
        #expect(Panel.menuBarText(.savings, icon: icon, savings: saving) == "−$50/day")
        #expect(Panel.menuBarText(.savings, icon: icon, savings: costing) == "+$3/day")
        #expect(Panel.menuBarText(.savings, icon: icon, savings: defaults) == nil)
        #expect(Panel.menuBarText(.savings, icon: icon, savings: nil) == nil)
    }

    @Test func dollars() {
        #expect(Format.dollars(1297.4) == "$1,297")
        #expect(Format.dollars(4.25) == "$4.3" || Format.dollars(4.25) == "$4.2")
        #expect(Format.dollars(-12) == "−$12")
        #expect(Format.dollars(0, whole: true) == "$0")
    }
}

struct SavingsCalendarTests {
    @Test func keepsTheLastDayWhereDaylightSavingStartsAtMidnight() throws {
        guard case .result(var r) = try EngineAPI.decode(Fixture.data("result")) else { throw CancellationError() }
        var g = r.groups[0]
        // Chile moved its clocks from 00:00 to 01:00 on 2026-09-06
        g.daily = ["2026-09-05", "2026-09-08"].map {
            Day(date: $0, usd: -1, min: 0, compactions: 0, refCompactions: 0, observed: 0, observedIdle: 0)
        }
        r.groups = [g]
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/Santiago"))
        let s = try #require(Panel.savings(r, calendar: cal))
        #expect(s.days.count == 4)
        #expect(s.days.map(\.usd) == [1, 0, 0, 1])
    }

    @Test func aGroupWithoutTheSeriesHidesThePartialSum() throws {
        guard case .result(var r) = try EngineAPI.decode(Fixture.data("result")) else { throw CancellationError() }
        r.groups[0].daily = nil  // a harness whose stored result predates the series
        #expect(Panel.savings(r) == nil)
    }
}
