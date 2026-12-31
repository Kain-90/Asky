import Foundation
import Testing
@testable import Adapters

@Suite("AlmaAdaptersEnhancements")
struct AlmaAdaptersEnhancementTests {


    @Test func calendarOverlapAndLocalDaySpanHandleMidnightBoundariesAccurately() throws {
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = shanghai

        func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
            cal.date(from: DateComponents(timeZone: shanghai, year: y, month: m, day: d, hour: h, minute: min))!
        }

        let rangeStart = date(2026, 5, 10, 0, 0)
        let rangeEnd = date(2026, 5, 11, 0, 0)

        // Previous day's all-day event ending exactly at 2026-05-10 00:00:00 has ZERO overlap with May 10.
        #expect(!EventKitBridge.overlaps(eventStart: date(2026, 5, 9, 0, 0), eventEnd: rangeStart, rangeStart: rangeStart, rangeEnd: rangeEnd))
        // Next day's all-day event starting exactly at 2026-05-11 00:00:00 has ZERO overlap with May 10.
        #expect(!EventKitBridge.overlaps(eventStart: rangeEnd, eventEnd: date(2026, 5, 12, 0, 0), rangeStart: rangeStart, rangeEnd: rangeEnd))
        // Spanning event ending 1 minute after midnight overlaps May 10.
        #expect(EventKitBridge.overlaps(eventStart: date(2026, 5, 9, 23, 0), eventEnd: date(2026, 5, 10, 0, 1), rangeStart: rangeStart, rangeEnd: rangeEnd))

        // Single-day all-day event ending at next day's midnight belongs to startDay only.
        let oneDay = EventKitBridge.localDaySpan(start: date(2026, 5, 10, 0, 0), end: date(2026, 5, 11, 0, 0), timeZone: shanghai)
        #expect(oneDay.startDay == "2026-05-10")
        #expect(oneDay.endDay == "2026-05-10")

        // Three-day event ending at 2026-05-13 00:00:00 covers May 10..12.
        let multiDay = EventKitBridge.localDaySpan(start: date(2026, 5, 10, 0, 0), end: date(2026, 5, 13, 0, 0), timeZone: shanghai)
        #expect(multiDay.startDay == "2026-05-10")
        #expect(multiDay.endDay == "2026-05-12")

        // Zero-duration event stays on start day.
        let instant = EventKitBridge.localDaySpan(start: date(2026, 5, 10, 9, 0), end: date(2026, 5, 10, 9, 0), timeZone: shanghai)
        #expect(instant.startDay == "2026-05-10")
        #expect(instant.endDay == "2026-05-10")
    }

}
