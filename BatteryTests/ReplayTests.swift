import Foundation
import Testing
@testable import battery

/// Replays a real export through the current formulas, on the Mac only. Runs when `BATTERY_REPLAY` names an
/// export file and `BATTERY_REPLAY_AT` a moment (seconds since 1970); writes a summary to `BATTERY_REPLAY_OUT`.
/// Skipped otherwise, so no one's data is ever part of the test run.
@Suite struct ReplayTests {
    @Test func replayAnExport() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["BATTERY_REPLAY"], let out = env["BATTERY_REPLAY_OUT"], let at = env["BATTERY_REPLAY_AT"].flatMap(Double.init) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(ExportFile.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: file.timeZone) ?? .current
        let now = Date(timeIntervalSince1970: at)
        var raw = RawData(file.readings)
        raw.to = now
        let result = Engine.run(raw: raw, tuning: Tuning(), now: now, calendar: cal)
        var lines = ["day,start,wake,now,low,chargedSleep,chargedRest,restMin,drainStress,drainActivity,drainIdle,stressAvg,stressHigh,lowMin,medMin,highMin,sleepScore,dur,bed,int,restore"]
        for d in result.days.suffix(14) {
            let s = d.sleep
            let f = { (v: Double?) in v.map { String(format: "%.1f", $0) } ?? "" }
            lines.append([ISO8601DateFormatter().string(from: d.day), f(d.batteryStart), f(d.wakeLevel), f(d.batteryNow), f(d.batteryLow),
                           f(d.chargedSleep), f(d.chargedRest), f(d.restMin), f(d.drainedStress), f(d.drainedActivity), f(d.drainedIdle),
                           d.stressAvg.map(String.init) ?? "", d.stressHi.map(String.init) ?? "", f(d.lowMin), f(d.medMin), f(d.highMin),
                           s.map { String($0.score) } ?? "", s.map { String($0.durationPts) } ?? "", s.map { String($0.bedtimePts) } ?? "",
                           s.map { String($0.interruptionPts) } ?? "", s.map { String($0.restorePts) } ?? ""].joined(separator: ","))
        }
        try lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
    }
}
