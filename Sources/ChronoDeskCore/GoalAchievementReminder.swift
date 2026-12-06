import Foundation

/// Keeps local presentation history outside the restorable work-record database.
public final class GoalAchievementReminder {
    private let defaults: UserDefaults
    private let shownGoalsKey: String
    private var observationDate: String?
    private var previousMet: [WorkGoalKind: Bool] = [:]
    private var previousEnabled: Set<WorkGoalKind> = []
    private var pending: Set<WorkGoalKind> = []
    private var inFlight: Set<WorkGoalKind> = []

    public init(defaults: UserDefaults = .standard, key: String = "goalAchievementReminder.shownGoals") {
        self.defaults = defaults
        shownGoalsKey = key
    }

    /// Returns each newly eligible batch once, reserving it until presentation is acknowledged.
    public func observe(at date: Date, forecasts: [WorkGoalKind: GoalForecast], enabled: Set<WorkGoalKind>,
                        canPresent: Bool, calendar: LocalDayCalendar = LocalDayCalendar()) -> Set<WorkGoalKind> {
        let day = calendar.dateString(date)
        let met = Dictionary(uniqueKeysWithValues: forecasts.compactMap { kind, forecast -> (WorkGoalKind, Bool)? in
            switch forecast.state {
            case .unavailable, .deleted, .disabled, .unconfirmed: return nil
            case .met: return (kind, true)
            default: return (kind, false)
            }
        })
        guard observationDate == day else {
            observationDate = day
            previousMet = met
            previousEnabled = enabled
            pending = []
            inFlight = []
            return []
        }

        let stillMet = Set(met.compactMap { $0.value ? $0.key : nil }).intersection(enabled)
        pending.formIntersection(stillMet)
        inFlight.formIntersection(stillMet)
        let shown = Set(defaults.stringArray(forKey: shownGoalsKey) ?? [])
        for kind in stillMet where previousEnabled.contains(kind) && previousMet[kind] == false {
            if !shown.contains(token(kind, day: day)) { pending.insert(kind) }
        }
        previousMet = met
        previousEnabled = enabled
        guard canPresent else {
            pending.formUnion(inFlight)
            inFlight = []
            return []
        }
        let ready = pending.subtracting(inFlight).filter { !shown.contains(token($0, day: day)) }
        pending.subtract(ready)
        inFlight.formUnion(ready)
        return Set(ready)
    }

    public func didPresent(_ goals: Set<WorkGoalKind>, at date: Date,
                           calendar: LocalDayCalendar = LocalDayCalendar()) {
        let day = calendar.dateString(date)
        guard observationDate == day else { return }
        let presented = goals.intersection(inFlight)
        guard !presented.isEmpty else { return }
        var shown = Set(defaults.stringArray(forKey: shownGoalsKey) ?? [])
        for kind in presented { shown.insert(token(kind, day: day)) }
        defaults.set(shown.sorted(), forKey: shownGoalsKey)
        inFlight.subtract(presented)
        pending.subtract(presented)
    }

    /// Establishes a fresh baseline after explicit data or settings changes, preserving daily history.
    public func resetObservation() {
        observationDate = nil
        previousMet = [:]
        previousEnabled = []
        pending = []
        inFlight = []
    }

    private func token(_ kind: WorkGoalKind, day: String) -> String { day + ":" + kind.rawValue }
}
