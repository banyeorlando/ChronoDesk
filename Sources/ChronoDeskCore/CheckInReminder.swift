import Foundation

/// Daily presentation state is local to this installation, separate from restorable work records.
public final class CheckInReminder {
    public private(set) var pendingDate: String?
    private let defaults: UserDefaults
    private let shownDatesKey: String

    public init(defaults: UserDefaults = .standard, key: String = "checkInReminder.shownDates") {
        self.defaults = defaults
        self.shownDatesKey = key
    }

    public func request(at date: Date, settings: AppSettings, screenLocked: Bool, sessionActive: Bool,
                        calendar: LocalDayCalendar = LocalDayCalendar()) -> Bool {
        guard pendingDate == nil,
              isEligible(at: date, settings: settings, screenLocked: screenLocked,
                         sessionActive: sessionActive, calendar: calendar) else { return false }
        pendingDate = calendar.dateString(date)
        return true
    }

    public func canPresent(at date: Date, settings: AppSettings, screenLocked: Bool, sessionActive: Bool,
                           calendar: LocalDayCalendar = LocalDayCalendar()) -> Bool {
        guard pendingDate == calendar.dateString(date),
              isEligible(at: date, settings: settings, screenLocked: screenLocked,
                         sessionActive: sessionActive, calendar: calendar) else {
            cancel()
            return false
        }
        return true
    }

    public func didPresent(at date: Date, calendar: LocalDayCalendar = LocalDayCalendar()) {
        let day = calendar.dateString(date)
        guard pendingDate == day else { cancel(); return }
        var shown = Set(defaults.stringArray(forKey: shownDatesKey) ?? [])
        shown.insert(day)
        defaults.set(shown.sorted(), forKey: shownDatesKey)
        cancel()
    }

    public func cancel() { pendingDate = nil }

    private func isEligible(at date: Date, settings: AppSettings, screenLocked: Bool, sessionActive: Bool,
                            calendar: LocalDayCalendar) -> Bool {
        guard settings.checkInReminderEnabled, !screenLocked, sessionActive else { return false }
        let parts = calendar.calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        guard minute >= settings.checkInReminderStartMinute else { return false }
        let shown = defaults.stringArray(forKey: shownDatesKey) ?? []
        return !shown.contains(calendar.dateString(date))
    }
}
