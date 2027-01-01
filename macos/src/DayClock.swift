enum DayPart: String {
    case night, morning, day, evening
}

enum DayClock {
    static let morningStart = 6
    static let morningEnd = 10
    static let sleepyStart = 23
    static let sleepyEnd = 6
    static let eveningStart = 18

    static func validClock(_ hour: Int, _ minute: Int) -> Bool {
        (0...23).contains(hour) && (0...59).contains(minute)
    }

    static func morningHour(_ hour: Int) -> Bool {
        hour >= morningStart && hour <= morningEnd
    }

    // 06:00–10:59. Minutes only document the inclusive clock; the hour still decides.
    static func morningHour(_ hour: Int, minute: Int) -> Bool {
        validClock(hour, minute) && morningHour(hour)
    }

    static func sleepyHour(_ hour: Int) -> Bool {
        hour >= sleepyStart || hour < sleepyEnd
    }

    // 23:00–05:59.
    static func sleepyHour(_ hour: Int, minute: Int) -> Bool {
        validClock(hour, minute) && sleepyHour(hour)
    }

    static func dayPart(_ hour: Int) -> DayPart {
        if sleepyHour(hour) { return .night }
        if morningHour(hour) { return .morning }
        if hour >= eveningStart { return .evening }
        return .day
    }

    static func dayPart(_ hour: Int, minute: Int) -> DayPart {
        validClock(hour, minute) ? dayPart(hour) : .day
    }

    // First morning meeting of the local calendar day. Same-day relaunch stays quiet.
    static func morningGreetDue(hour: Int, minute: Int, today: String, lastGreeted: String) -> Bool {
        morningHour(hour, minute: minute) && !today.isEmpty && today != lastGreeted
    }
}
