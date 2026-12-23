import Foundation
import Testing
@testable import battery

/// Invented figures throughout.
struct PressurePeriodTests {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }
    private func reading(_ month: Int, _ day: Int, _ hour: Int, _ top: Double, _ bottom: Double = 70) -> PressureReading {
        PressureReading(date: at(month, day, hour), systolic: top, diastolic: bottom)
    }

    @Test func aWeekHoldsItsSevenDaysAndComparesWithTheSevenBefore() {
        let all = [reading(3, 13, 23, 90)] + (0..<6).map { reading(3, 14, 1 + $0 * 3, 110) }
            + [reading(3, 21, 0, 120), reading(3, 27, 23, 122), reading(3, 28, 0, 200)]
        let week = PressurePeriod(.week, ending: at(3, 27, 15), all: all, calendar: cal)
        #expect(week.firstDay == at(3, 21) && week.lastDay == at(3, 27) && week.end == at(3, 28))
        #expect(week.readings.map(\.systolic) == [120, 122])
        #expect(week.earlier.count == 6 && week.change == 11)
    }

    @Test func tooLittleBeforeMeansNoComparison() {
        let week = PressurePeriod(.week, ending: at(3, 27), all: [reading(3, 15, 9, 100), reading(3, 26, 9, 120)], calendar: cal)
        #expect(week.change == nil)
        #expect(Reading.pressure(week) == "No reading reached 130/80.")
    }

    /// The clocks go forward on March 8, 2026, so that day has 23 hours.
    @Test func theGridPlacesReadingsByTheClock() {
        let all = [reading(3, 7, 1, 104), reading(3, 8, 9, 118), reading(3, 8, 23, 130), reading(3, 9, 8, 110), reading(3, 9, 9, 120)]
        let grid = PressurePeriod(.week, ending: at(3, 9), all: all, calendar: cal).grid
        #expect(grid.map(\.day) == [9, 8, 7, 6, 5, 4, 3].map { at(3, $0) })
        #expect(grid[0].slots[4]?.systolic == 115)
        #expect(grid[1].slots[4]?.systolic == 118 && grid[1].slots[11]?.systolic == 130)
        #expect(grid[2].slots[0]?.systolic == 104)
        #expect(grid[3].readings.isEmpty && grid[3].slots.allSatisfy { $0 == nil } && grid[3].slots.count == 12)
    }

    @Test func aMonthHasABarADayAndAYearABarAWeek() {
        let all = [reading(3, 9, 9, 110, 66), reading(3, 9, 15, 130, 74), reading(3, 27, 9, 118)]
        let month = PressurePeriod(.month, ending: at(3, 27), all: all, calendar: cal).bins
        #expect(month.map(\.start) == [at(3, 9), at(3, 27)] && month[0].lastDay == at(3, 9))
        #expect(month[0].systolic == 110...130 && month[0].diastolic == 66...74 && month[0].average.text == "120/70")
        let year = PressurePeriod(.year, ending: at(3, 27), all: all, calendar: cal).bins
        #expect(year.count == 2 && year.last?.start == at(3, 21) && year.last?.lastDay == at(3, 27))
    }

    @Test func highReadingsComeHighestFirstAndTheSentenceCountsThem() {
        let all = [reading(3, 27, 3, 108), reading(3, 27, 9, 131, 76), reading(3, 27, 13, 120, 81), reading(3, 27, 20, 136, 78)]
        let day = PressurePeriod(.day, ending: at(3, 27), all: all, calendar: cal)
        #expect(day.high.map(\.systolic) == [136, 131, 120])
        #expect(day.average(in: .night)?.systolic == 108 && day.average(in: .evening)?.systolic == 136)
        #expect(Reading.pressure(day) == "3 of 4 readings reached 130/80. Highest in the evening, at 136/78.")
    }

    @Test func oneValueADaySaysNothingAboutTheHour() {
        let week = PressurePeriod(.week, ending: at(3, 27), all: (21...27).map { reading(3, $0, 12, 118) }, calendar: cal)
        #expect(!week.hasHours && week.dailyAverages.count == 7)
        #expect(Reading.pressure(PressurePeriod(.week, ending: at(1, 5), all: [], calendar: cal)) == "Nothing reached Apple Health in this period.")
    }

    /// The page reads a year; the export still holds only the days it covers.
    @Test func theExportLeavesOutOlderBloodPressure() {
        var raw = RawData(from: at(3, 1), to: at(3, 28))
        raw.pressure = [reading(1, 5, 9, 111), reading(3, 5, 9, 112)]
        #expect(ExportFile.Readings(raw).bloodPressure.rows.map { $0[1] } == [112])
    }

    /// Every span on the invented history fits the hero's four lines.
    @Test(arguments: PressureSpan.allCases) func theSentenceIsShortAndClean(_ span: PressureSpan) {
        let raw = DemoData.make(days: 62, now: .now, calendar: .current)
        for back in [0, 1, 40, 120] {
            let text = Reading.pressure(PressurePeriod(span, ending: .now.addingTimeInterval(Double(-back) * 86400), all: raw.pressure, calendar: .current))
            #expect(!text.isEmpty && text.count <= 170 && !text.contains("  ") && !text.contains("nan"), "\(text)")
        }
    }
}
