import Foundation
import UserNotifications

/// When this copy of Latent stops opening. A free Apple account signs an app for 7 days at a time; after that it has to
/// be installed again (over the top: the roll lives inside the app). nil in the Simulator and for App Store copies.
enum AppExpiry {
    static let date: Date? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(date(in:))

    /// The profile is a signed envelope around a plain property list.
    static func date(in profile: Data) -> Date? {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: profile[start.lowerBound..<end.upperBound], format: nil)
        else { return nil }
        return (plist as? [String: Any])?["ExpirationDate"] as? Date
    }

    /// Warn from two days before.
    static let warnAhead: TimeInterval = 2 * 86_400

    static func isSoon(_ expiry: Date, now: Date = Date()) -> Bool { expiry.timeIntervalSince(now) < warnAhead }

    /// Whether to put up the alert: close to the end, and not told in the last 20 hours.
    static func shouldTell(_ expiry: Date?, told: Date?, now: Date = Date()) -> Bool {
        guard let expiry, isSoon(expiry, now: now) else { return false }
        return told.map { now.timeIntervalSince($0) > 20 * 3600 || $0 > now } ?? true
    }

    static func text(_ expiry: Date) -> String {
        expiry.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute())
    }

    // MARK: the reminder

    private static let reminderID = "expiry"

    /// A day ahead, moved into waking hours (9 am to 9 pm); nil if that has passed.
    static func reminderDate(for expiry: Date, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        var at = expiry.addingTimeInterval(-86_400)
        let hour = calendar.component(.hour, from: at)
        if hour >= 21 { at = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: at) ?? at }
        else if hour < 9 {
            let before = calendar.date(byAdding: .day, value: -1, to: at) ?? at
            at = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: before) ?? at
        }
        return at > now ? at : nil
    }

    /// Sets the reminder for this copy's date, or takes it away. A newer install has a later date, so this runs at every
    /// launch. False if notifications aren't allowed. Only asks when `ask`.
    static func setReminder(_ on: Bool, ask: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard on, let expiry = date else {
            center.removePendingNotificationRequests(withIdentifiers: [reminderID])
            return true
        }
        if ask { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
        guard await center.notificationSettings().authorizationStatus == .authorized else { return false }
        center.removePendingNotificationRequests(withIdentifiers: [reminderID])
        guard let at = reminderDate(for: expiry) else { return true }
        let content = UNMutableNotificationContent()
        content.title = "Caramel stops opening soon"
        content.body = "Install it again before \(text(expiry)). Your roll stays."
        content.sound = .default
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        try? await center.add(UNNotificationRequest(identifier: reminderID, content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        return true
    }
}
