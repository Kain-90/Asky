import Foundation

/// Date and time values shared by the calendar and plugin forms.
enum ChatForm {
    enum TimeUnit: String, CaseIterable, Identifiable {
        case hour, minute, second
        var id: String { rawValue }
        var label: String {
            switch self { case .hour: "小时"; case .minute: "分钟"; case .second: "秒钟" }
        }
        var calendarComponent: Calendar.Component {
            switch self { case .hour: .hour; case .minute: .minute; case .second: .second }
        }
    }

    struct Field: Equatable, Identifiable {
        enum Kind: String {
            case date, time, datetime, duration
            case datetimeRange = "datetime_range"
            case dateRange = "date_range"
            case timeRange = "time_range"
        }
        let id: String
        let type: Kind
        let label: String
        let required: Bool?
        let components: [TimeUnit]?

        var timeUnits: [TimeUnit] { components ?? (type == .duration ? [.minute, .second] : [.hour, .minute]) }
        func maximum(at index: Int) -> Int {
            type == .duration && index == 0 ? 99 : timeUnits[index] == .hour ? 23 : 59
        }
        func temporalValues(_ value: String) -> [Int]? {
            let parts = value.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == timeUnits.count else { return nil }
            var result: [Int] = []
            for (index, part) in parts.enumerated() {
                guard part.utf8.count == 2, part.utf8.allSatisfy({ (48...57).contains($0) }),
                      let number = Int(part), number <= maximum(at: index) else { return nil }
                result.append(number)
            }
            return result
        }
        func temporalString(_ values: [Int]) -> String {
            values.map { String(format: "%02d", $0) }.joined(separator: ":")
        }
        /// Strict `yyyy-MM-dd HH:mm` (or requested time components) validation for `datetime` fields.
        func dateTimeComponents(_ value: String) -> (date: Date, time: [Int])? {
            let parts = value.split(separator: " ", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let date = ChatForm.date(String(parts[0])),
                  let time = temporalValues(String(parts[1])) else { return nil }
            return (date, time)
        }
        func dateTimeString(date: Date, time: [Int]) -> String {
            "\(ChatForm.dateString(date)) \(temporalString(time))"
        }
        func initialDateTime(now: Date = Date()) -> String {
            dateTimeString(date: now, time: initialTemporalValues(now: now))
        }
        func combinedInstant(date: Date, time: [Int], calendar: Calendar = .current) -> Date? {
            var comps = calendar.dateComponents([.year, .month, .day], from: date)
            comps.hour = 0
            comps.minute = 0
            comps.second = 0
            for (unit, number) in zip(timeUnits, time) {
                switch unit {
                case .hour: comps.hour = number
                case .minute: comps.minute = number
                case .second: comps.second = number
                }
            }
            return calendar.date(from: comps)
        }
        func temporalRank(_ values: [Int]) -> Int {
            var total = 0
            for (unit, number) in zip(timeUnits, values) {
                switch unit {
                case .hour: total += number * 3600
                case .minute: total += number * 60
                case .second: total += number
                }
            }
            return total
        }
        func dateTimeRangeString(startDate: Date, startTime: [Int], endDate: Date, endTime: [Int]) -> String {
            let startDay = ChatForm.dateString(startDate)
            let endDay = ChatForm.dateString(endDate)
            if startDay == endDay {
                return "\(startDay) \(temporalString(startTime))\(ChatForm.rangeSeparator)\(temporalString(endTime))"
            }
            return "\(startDay) \(temporalString(startTime))\(ChatForm.rangeSeparator)\(endDay) \(temporalString(endTime))"
        }
        func partialDateTimeRangeString(startDate: Date, startTime: [Int]) -> String {
            "\(dateTimeString(date: startDate, time: startTime))\(ChatForm.rangeSeparator)"
        }
        func partialDateTimeRangeStart(_ value: String) -> (startDate: Date, startTime: [Int])? {
            guard let left = ChatForm.partialRangeStart(value),
                  let start = dateTimeComponents(left) else { return nil }
            return (start.date, start.time)
        }
        /// Strict validation for `datetime_range` (canonical `yyyy-MM-dd HH:mm – HH:mm` or `yyyy-MM-dd HH:mm – yyyy-MM-dd HH:mm`).
        func dateTimeRangeComponents(_ value: String) -> (startDate: Date, startTime: [Int], endDate: Date, endTime: [Int])? {
            guard let (left, right) = ChatForm.splitRangeParts(value, allowUnspacedHyphen: false),
                  let start = dateTimeComponents(left) else { return nil }
            let endDate: Date
            let endTime: [Int]
            if let fullEnd = dateTimeComponents(right) {
                endDate = fullEnd.date
                endTime = fullEnd.time
            } else if let sameDayTime = temporalValues(right) {
                endDate = start.date
                endTime = sameDayTime
            } else {
                return nil
            }
            guard let startInstant = combinedInstant(date: start.date, time: start.time),
                  let endInstant = combinedInstant(date: endDate, time: endTime),
                  endInstant > startInstant else { return nil }
            return (start.date, start.time, endDate, endTime)
        }
        func initialDateTimeRange(now: Date = Date()) -> String {
            let calendar = Calendar.current
            let start = now
            let end = calendar.date(byAdding: .hour, value: 1, to: start) ?? start.addingTimeInterval(3600)
            return dateTimeRangeString(
                startDate: start,
                startTime: initialTemporalValues(now: start),
                endDate: end,
                endTime: initialTemporalValues(now: end)
            )
        }
        func dateRangeString(start: Date, end: Date) -> String {
            "\(ChatForm.dateString(start))\(ChatForm.rangeSeparator)\(ChatForm.dateString(end))"
        }
        func partialDateRangeString(start: Date) -> String {
            "\(ChatForm.dateString(start))\(ChatForm.rangeSeparator)"
        }
        func partialDateRangeStart(_ value: String) -> Date? {
            guard let left = ChatForm.partialRangeStart(value) else { return nil }
            return ChatForm.date(left)
        }
        func dateRangeComponents(_ value: String) -> (start: Date, end: Date)? {
            guard let (left, right) = ChatForm.splitRangeParts(value, allowUnspacedHyphen: false),
                  let start = ChatForm.date(left),
                  let end = ChatForm.date(right),
                  end >= start else { return nil }
            return (start, end)
        }
        func initialDateRange(now: Date = Date()) -> String {
            let end = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
            return dateRangeString(start: now, end: end)
        }
        func timeRangeString(start: [Int], end: [Int]) -> String {
            "\(temporalString(start))\(ChatForm.rangeSeparator)\(temporalString(end))"
        }
        func partialTimeRangeString(start: [Int]) -> String {
            "\(temporalString(start))\(ChatForm.rangeSeparator)"
        }
        func partialTimeRangeStart(_ value: String) -> [Int]? {
            guard let left = ChatForm.partialRangeStart(value) else { return nil }
            return temporalValues(left)
        }
        func displayRangeValue(_ value: String) -> String {
            switch type {
            case .datetimeRange:
                if value.isEmpty { return initialDateTimeRange() }
                if partialDateTimeRangeStart(value) != nil {
                    return value + NSLocalizedString("选择结束时间", comment: "")
                }
                return value
            case .dateRange:
                if value.isEmpty { return initialDateRange() }
                if partialDateRangeStart(value) != nil {
                    return value + NSLocalizedString("选择结束日期", comment: "")
                }
                return value
            case .timeRange:
                if value.isEmpty { return initialTimeRange() }
                if partialTimeRangeStart(value) != nil {
                    return value + NSLocalizedString("选择结束时间", comment: "")
                }
                return value
            default:
                return value
            }
        }
        func timeRangeComponents(_ value: String) -> (start: [Int], end: [Int])? {
            guard let (left, right) = ChatForm.splitRangeParts(value, allowUnspacedHyphen: true),
                  let start = temporalValues(left),
                  let end = temporalValues(right),
                  temporalRank(end) > temporalRank(start) else { return nil }
            return (start, end)
        }
        func initialTimeRange(now: Date = Date()) -> String {
            let startValues = initialTemporalValues(now: now)
            let startInstant = combinedInstant(date: now, time: startValues) ?? now
            let calendar = Calendar.current
            if let endInstant = calendar.date(byAdding: .hour, value: 1, to: startInstant),
               calendar.isDate(endInstant, inSameDayAs: startInstant) {
                let endValues = initialTemporalValues(now: endInstant)
                if temporalRank(endValues) > temporalRank(startValues) {
                    return timeRangeString(start: startValues, end: endValues)
                }
            }
            let maxEnd = timeUnits.enumerated().map { maximum(at: $0.offset) }
            if temporalRank(maxEnd) > temporalRank(startValues) {
                return timeRangeString(start: startValues, end: maxEnd)
            }
            let fallbackStart = timeUnits.map { $0 == .hour ? 9 : 0 }
            let fallbackEnd = timeUnits.map { $0 == .hour ? 10 : ($0 == .minute ? 30 : 30) }
            return timeRangeString(start: fallbackStart, end: fallbackEnd)
        }
        func initialTemporalValues(now: Date = Date()) -> [Int] {
            timeUnits.map { type == .duration ? 0 : Calendar.current.component($0.calendarComponent, from: now) }
        }
        func accepts(_ answer: [String]) -> Bool {
            if required == true && answer.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { return false }
            switch type {
            case .date: return answer.count <= 1 && answer.allSatisfy { ChatForm.date($0) != nil }
            case .time, .duration: return answer.count <= 1 && answer.allSatisfy { temporalValues($0) != nil }
            case .datetime: return answer.count <= 1 && answer.allSatisfy { dateTimeComponents($0) != nil }
            case .datetimeRange: return answer.count <= 1 && answer.allSatisfy { dateTimeRangeComponents($0) != nil }
            case .dateRange: return answer.count <= 1 && answer.allSatisfy { dateRangeComponents($0) != nil }
            case .timeRange: return answer.count <= 1 && answer.allSatisfy { timeRangeComponents($0) != nil }
            }
        }

    }
    static let rangeSeparator = " – "

    static func partialRangeStart(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("–") else { return nil }
        let left = trimmed.dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
        return left.isEmpty ? nil : left
    }

    static func splitRangeParts(_ raw: String, allowUnspacedHyphen: Bool) -> (String, String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var separators = [" – ", " — ", " ~ ", " 至 ", " to ", " - ", "–", "—", "~", "至"]
        if allowUnspacedHyphen { separators.append("-") }
        for separator in separators {
            if let range = trimmed.range(of: separator) {
                let left = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !left.isEmpty, !right.isEmpty else { return nil }
                return (left, right)
            }
        }
        return nil
    }

    static func date(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        return Self.withDayFormatter { formatter in
            guard let date = formatter.date(from: value), formatter.string(from: date) == value else { return nil }
            return date
        }
    }
    static func dateString(_ date: Date) -> String {
        Self.withDayFormatter { $0.string(from: date) }
    }
    private static let dayFormatterLock = NSLock()
    private static let cachedDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()
    private static func withDayFormatter<T>(_ body: (DateFormatter) -> T) -> T {
        dayFormatterLock.lock()
        defer { dayFormatterLock.unlock() }
        let current = TimeZone.current
        if cachedDayFormatter.timeZone != current {
            cachedDayFormatter.timeZone = current
        }
        return body(cachedDayFormatter)
    }
}
