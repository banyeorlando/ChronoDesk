import Foundation
import Testing
@testable import ChronoDeskCore

private let rangeCalendar = LocalDayCalendar(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)

@Test func dateRangeDraftSelectsStartThenEndWithoutChangingAppliedRange() throws {
    let original = DateRange(from: "2026-10-01", through: "2026-10-23")
    var draft = DateRangeDraft(range: original, calendar: rangeCalendar)
    draft.select(try rangeCalendar.date(from: "2026-10-05"))
    #expect(draft.startText == "2026-10-05")
    #expect(draft.endText.isEmpty)
    #expect(draft.awaitingEnd)
    #expect(throws: DateRangeDraft.ValidationError.invalidEnd) {
        try draft.validatedRange(today: "2026-10-23")
    }
    draft.select(try rangeCalendar.date(from: "2026-10-15"))
    #expect(!draft.awaitingEnd)
    #expect(try draft.validatedRange(today: "2026-10-23") == DateRange(from: "2026-10-05", through: "2026-10-15"))
    #expect(original == DateRange(from: "2026-10-01", through: "2026-10-23"))
}

@Test func dateRangeDraftOrdersCalendarClicksAndAllowsOneDay() throws {
    var draft = DateRangeDraft(range: DateRange(from: "2026-10-01", through: "2026-10-23"), calendar: rangeCalendar)
    draft.select(try rangeCalendar.date(from: "2026-10-15"))
    draft.select(try rangeCalendar.date(from: "2026-09-30"))
    #expect(try draft.validatedRange(today: "2026-10-23") == DateRange(from: "2026-09-30", through: "2026-10-15"))
    let day = try rangeCalendar.date(from: "2026-10-10")
    draft.select(day); draft.select(day)
    #expect(try draft.validatedRange(today: "2026-10-23") == DateRange(from: "2026-10-10", through: "2026-10-10"))
}

@Test(arguments: [
    ("", "2026-10-23", DateRangeDraft.ValidationError.invalidStart),
    ("2026-02-30", "2026-10-23", .invalidStart),
    ("2026-10-01", "bad date", .invalidEnd),
    ("2026-10-24", "2026-10-23", .reversed),
    ("2026-10-01", "2026-10-24", .future),
])
func dateRangeDraftPreservesInvalidTextUntilCorrected(_ start: String, _ end: String,
                                                     _ error: DateRangeDraft.ValidationError) throws {
    var draft = DateRangeDraft(range: DateRange(from: "2026-10-01", through: "2026-10-23"), calendar: rangeCalendar)
    draft.updateText(start: start, end: end)
    #expect(throws: error) { try draft.validatedRange(today: "2026-10-23") }
    #expect(draft.startText == start && draft.endText == end)
    draft.updateText(start: " 2026-09-30 ", end: "2026-10-10")
    #expect(try draft.validatedRange(today: "2026-10-23") == DateRange(from: "2026-09-30", through: "2026-10-10"))
}

@Test func dateRangeTextEditingStartsANewCalendarSelectionAndValidatesLeapDays() throws {
    var draft = DateRangeDraft(range: DateRange(from: "2024-02-28", through: "2024-03-01"), calendar: rangeCalendar)
    draft.select(try rangeCalendar.date(from: "2024-02-28"))
    draft.updateText(start: "2024-02-29", end: "2024-03-01")
    #expect(!draft.awaitingEnd)
    #expect(try draft.validatedRange(today: "2024-03-01") == DateRange(from: "2024-02-29", through: "2024-03-01"))
    draft.select(try rangeCalendar.date(from: "2024-02-27"))
    #expect(draft.awaitingEnd && draft.endText.isEmpty)
}
