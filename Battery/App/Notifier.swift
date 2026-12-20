import Foundation
import UserNotifications

/// Posts Battery's notifications. All are local to the phone: nothing is sent to a server, and the words come
/// from `Nudge`. It is called after every read of Apple Health, including the ones the system wakes the app for,
/// which is what lets the morning and high-stress ones arrive with the app closed. Those wake-ups come about
/// hourly at best, so "stress has been high" can be up to an hour late; that is the system's limit, not a choice.
final class Notifier {
    static let shared = Notifier()
    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard
    private static let morningSent = "notifyMorningSentAt", stressSent = "notifyStressSentAt", eveningID = "battery.evening"
    private static let tipSent = "notifyTipSentAt", easedFor = "notifyEasedFor", lastNow = "notifyLastImmediateAt"
    /// Hours kept between two notifications sent on the spot, so a busy day does not turn into a stream. The morning one is exempt.
    static let quietHours = 2.0
    /// When the evening notification is delivered unless Settings says otherwise: 9 PM, as minutes from midnight.
    static let eveningDefault = 21 * 60

    /// Asks once for permission to show notifications. True when they are allowed.
    func allow() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// True when the person has said no to notifications in the system's own settings.
    func isDenied() async -> Bool {
        await center.notificationSettings().authorizationStatus == .denied
    }

    func isAllowed() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    /// Looks at the day as just worked out and sends or schedules whatever is due.
    func update(today: DayResult?, baselines: Baselines, tuning: Tuning, morning: Bool, evening: Bool, stress: Bool, tips: Bool,
                eveningAt: Int = Notifier.eveningDefault, stressNeeded: Double = Nudge.highMinutes,
                now: Date = .now, calendar: Calendar) async {
        guard let today, today.isToday, morning || evening || stress || tips, await isAllowed() else {
            if !evening { center.removePendingNotificationRequests(withIdentifiers: [Self.eveningID]) }
            return
        }
        if morning, Nudge.morningIsDue(today, now: now, lastSent: defaults.object(forKey: Self.morningSent) as? Date, calendar: calendar),
           let message = Nudge.morning(today, baselines: baselines, tuning: tuning) {
            defaults.set(now, forKey: Self.morningSent)
            await post(message, id: "battery.morning", at: nil)
        }
        if stress, quiet(now), Nudge.highStressIsDue(today, now: now, lastSent: defaults.object(forKey: Self.stressSent) as? Date, tuning: tuning, needed: stressNeeded),
           let message = Nudge.highStress(today, now: now, tuning: tuning, needed: stressNeeded) {
            defaults.set(now, forKey: Self.stressSent)
            defaults.set(now, forKey: Self.lastNow)
            await post(message, id: "battery.stress", at: nil)
        }
        let highAt = defaults.object(forKey: Self.stressSent) as? Date
        if stress, let message = Nudge.eased(today, now: now, tuning: tuning, highSentAt: highAt, easedFor: defaults.object(forKey: Self.easedFor) as? Date) {
            defaults.set(highAt, forKey: Self.easedFor)
            await post(message, id: "battery.eased", at: nil)
        }
        if tips, quiet(now), let message = Nudge.batteryTip(today, now: now, baselines: baselines, tuning: tuning,
                                                            lastSent: defaults.object(forKey: Self.tipSent) as? Date, calendar: calendar) {
            defaults.set(now, forKey: Self.tipSent)
            defaults.set(now, forKey: Self.lastNow)
            await post(message, id: "battery.tip", at: nil)
        }
        // The evening one is set ahead of time and rewritten on every read, so when its hour comes it carries
        // the latest numbers the app had. Past its hour there is nothing left to set for today.
        if evening, let at = calendar.date(bySettingHour: eveningAt / 60, minute: eveningAt % 60, second: 0, of: now), at > now,
           let message = Nudge.evening(today, baselines: baselines, tuning: tuning) {
            await post(message, id: Self.eveningID, at: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: at))
        } else if !evening {
            center.removePendingNotificationRequests(withIdentifiers: [Self.eveningID])
        }
    }

    /// True when enough time has passed since the last notification sent on the spot.
    private func quiet(_ now: Date) -> Bool {
        guard let last = defaults.object(forKey: Self.lastNow) as? Date else { return true }
        return now.timeIntervalSince(last) >= Self.quietHours * 3600
    }

    /// Shows all three now with the current numbers, to see how they read. Used by the row in Settings.
    func preview(today: DayResult, baselines: Baselines, tuning: Tuning) async {
        let samples: [Nudge.Message?] = [
            Nudge.morning(today, baselines: baselines, tuning: tuning),
            Nudge.Message(title: "Your battery is still at 68", body: "Room for a walk or a workout this evening."),
            Nudge.evening(today, baselines: baselines, tuning: tuning),
            Nudge.Message(title: "Your stress has been high", body: "35m of the last hour were in the high zone. A good moment for a break."),
            Nudge.Message(title: "Your stress has eased", body: "It is 24 now, back in the low zone."),
        ]
        for (i, message) in samples.enumerated() {
            guard let message else { continue }
            let content = UNMutableNotificationContent()
            content.title = message.title
            content.body = message.body
            try? await center.add(UNNotificationRequest(identifier: "battery.preview.\(i)", content: content,
                                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: Double(4 + i * 2), repeats: false)))
        }
    }

    private func post(_ message: Nudge.Message, id: String, at: DateComponents?) async {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default
        let trigger = at.map { UNCalendarNotificationTrigger(dateMatching: $0, repeats: false) }
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
