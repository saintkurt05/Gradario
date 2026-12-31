import Foundation

/// All user-visible number and date formatting. Add a case here (ask the Lead) rather than formatting inline.
enum Fmt {
    /// 3.5 → "3.500"; nil → "–"
    static func gpa(_ v: Double?) -> String { v.map { String(format: "%.3f", $0) } ?? "–" }
    /// 0.8765 → "87.7%"; whole numbers drop the decimal: 0.6 → "60%"
    static func percent(_ v: Double?) -> String {
        guard let v else { return "–" }
        let p = (v * 1000).rounded() / 10
        return p == p.rounded() ? String(format: "%.0f%%", p) : String(format: "%.1f%%", p)
    }
    /// 0.995 → "99.50%", where the second decimal matters
    static func exactPercent(_ v: Double) -> String { String(format: "%.2f%%", v * 100) }
    /// 3 → "3", 1.5 → "1.5"
    static func units(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
    /// 450 → "7:30 AM" (follows the device's 12/24-hour setting)
    static func time(_ minutes: Int) -> String { date(minutes: minutes).formatted(date: .omitted, time: .shortened) }
    static func timeRange(_ start: Int, _ end: Int) -> String { "\(time(start)) – \(time(end))" }
    /// Minutes after midnight ↔ Date, for DatePicker bindings.
    static func date(minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
    }
    static func minutes(from date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
    /// "Fri, Jan 9"; adds the year when it isn't this year.
    static func day(_ date: Date) -> String {
        let sameYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        let style = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day()
        return date.formatted(sameYear ? style : style.year())
    }
    /// 1 = Sunday … 7 = Saturday
    static func weekdayShort(_ weekday: Int) -> String { Calendar.current.shortWeekdaySymbols[max(0, min(6, weekday - 1))] }
    static func weekdayFull(_ weekday: Int) -> String { Calendar.current.weekdaySymbols[max(0, min(6, weekday - 1))] }
    /// "2026-12-30" in the local calendar, for HabitRule.checkedDays
    static func dayKey(_ date: Date = .now) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    /// Accepts "dlsu.instructure.com/x" as well as full links. Only http(s) links are returned.
    static func webURL(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        let full = t.contains("://") ? t : "https://" + t
        guard let u = URL(string: full), let s = u.scheme?.lowercased(), ["http", "https"].contains(s), u.host() != nil else { return nil }
        return u
    }
    static func mailURL(_ address: String) -> URL? {
        let t = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("@"), !t.contains(" ") else { return nil }
        return URL(string: "mailto:\(t)")
    }
}

enum DueUrgency: Equatable {
    case none, overdue, today, inDays(Int)

    init(_ due: Date?, hasTime: Bool = false, now: Date = .now) {
        guard let due else { self = .none; return }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: due)).day ?? 0
        if days < 0 || (hasTime && due < now) { self = .overdue }
        else if days == 0 { self = .today }
        else { self = .inDays(days) }
    }

    init(_ task: TaskItem) { self.init(task.dueDate, hasTime: task.hasDueTime) }

    var label: String {
        switch self {
        case .none: "No date"
        case .overdue: "Overdue"
        case .today: "Today"
        case .inDays(1): "Tomorrow"
        case .inDays(let n): "In \(n) days"
        }
    }
    /// Today through 7 days from now. Overdue is counted separately, as in the workbook.
    var isWithinWeek: Bool {
        switch self {
        case .today: true
        case .inDays(let n): n <= 7
        default: false
        }
    }
}
