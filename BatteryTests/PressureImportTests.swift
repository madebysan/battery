import Foundation
import Testing
@testable import battery

/// Invented figures throughout.
struct PressureImportTests {
    private let now = ISO8601DateFormatter().date(from: "2026-02-01T00:00:00Z")!
    private let header = "date,start,middle,end,timezone,measurements,systolic_avg,diastolic_avg\n"

    private func read(_ rows: String) throws -> PressureImport.File {
        try PressureImport.read(Data((header + rows).utf8), now: now)
    }
    private func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func readsABlockAndPlacesItInTheMiddle() throws {
        let file = try read("2026-01-05,2026-01-05T22:00-05:00,2026-01-05T23:00-05:00,2026-01-06T00:00-05:00,x,3,110,70\n")
        let block = try #require(file.blocks.first)
        #expect(file.blocks.count == 1 && file.withoutZone == 0 && file.unusable == 0)
        #expect(block.start == at("2026-01-06T03:00:00Z"))
        #expect(block.middle == at("2026-01-06T04:00:00Z"))
        #expect(block.systolic == 110 && block.diastolic == 70 && block.measurements == 3)
    }

    @Test func eachRowKeepsItsOwnZone() throws {
        let file = try read("d,2026-01-05T08:00+09:00,,2026-01-05T10:00+09:00,x,1,110,70\nd,2026-01-05T08:00-05:00,,2026-01-05T10:00-05:00,x,1,112,72\n")
        #expect(file.blocks.map(\.start) == [at("2026-01-04T23:00:00Z"), at("2026-01-05T13:00:00Z")])
    }

    @Test func leavesOutRowsItCannotPlaceOrBelieve() throws {
        let file = try read("""
        d,2026-01-05T08:00,,2026-01-05T10:00,x,1,110,70
        d,2026-01-05T08:00-05:00,,2026-01-05T10:00-05:00,x,1,70,110
        d,2026-01-06T08:00-05:00,,2026-01-06T10:00-05:00,x,1,,70
        d,2026-02-03T08:00-05:00,,2026-02-03T10:00-05:00,x,1,110,70
        d,soon,,later,x,1,110,70
        d,2026-01-07T08:00-05:00,,2026-01-07T10:00-05:00,x,1,110,70
        d,2026-01-07T08:00-05:00,,2026-01-07T10:00-05:00,x,1,111,71

        """)
        #expect(file.blocks.count == 1)
        #expect(file.withoutZone == 1)
        // Upside down, a missing number, in the future, not a time, and a repeat.
        #expect(file.unusable == 5)
    }

    @Test func readsWindowsLinesQuotesAndAByteOrderMark() throws {
        let text = "\u{FEFF}Start,End,Systolic_avg,Diastolic_avg,note\r\n2026-01-05T08:00:00Z,2026-01-05T10:00:00Z,\"110\",70,\"a, \"\"b\"\"\"\r\n"
        #expect(try PressureImport.read(Data(text.utf8), now: now).blocks.count == 1)
    }

    @Test func saysWhatIsWrongWithAFile() {
        #expect(throws: PressureImport.Problem.missingColumns(["diastolic_avg"])) {
            try PressureImport.read(Data("start,end,systolic_avg\n".utf8), now: now)
        }
        #expect(throws: PressureImport.Problem.noRows) { try PressureImport.read(Data(), now: now) }
        #expect(throws: PressureImport.Problem.noRows) { try read("") }
        #expect(throws: PressureImport.Problem.notText) { try PressureImport.read(Data([0xFF, 0xFE, 0x00]), now: now) }
    }

    @Test func importingTwiceAddsNothingAndANewNumberReplaces() throws {
        let file = try read("d,2026-01-05T08:00-05:00,,2026-01-05T10:00-05:00,x,1,110,70\nd,2026-01-05T10:00-05:00,,2026-01-05T12:00-05:00,x,2,114,74\n")
        #expect(PressureImport.plan(file, existing: []).new.count == 2)
        let again = PressureImport.plan(file, existing: file.blocks)
        #expect(again.same == 2 && again.toSave.isEmpty)
        var partial = file.blocks
        partial[1].systolic = 113
        partial[1].measurements = 1
        let updated = PressureImport.plan(file, existing: partial)
        #expect(updated.same == 1 && updated.new.isEmpty && updated.changed == [file.blocks[1]])
    }

    @Test func aBandsDailyValueGivesWayToImportedDetail() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func stored(_ time: String, _ sys: Double, imported: Bool = false, source: String) -> PressureImport.Stored {
            .init(reading: PressureReading(date: at(time), systolic: sys, diastolic: 70), imported: imported, source: source)
        }
        let kept = PressureImport.withoutDoubles([
            stored("2026-01-05T12:00:00Z", 111, source: "Hilo Core"),
            stored("2026-01-05T09:00:00Z", 112, imported: true, source: "Battery"),
            stored("2026-01-05T18:00:00Z", 113, source: "Some cuff"),
            stored("2026-01-06T12:00:00Z", 114, source: "Hilo Core"),
        ], calendar: calendar)
        // The daily value stays on the day that has nothing better; a cuff reading always stays.
        #expect(kept.map(\.systolic) == [112, 113, 114])
    }
}
