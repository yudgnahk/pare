import Foundation

/// Date formats of the app's screens.
enum AppDateFormat {
    static let missing = "—"

    /// "21/9/26", for narrow table columns.
    static func shortDay(_ date: Date?) -> String {
        date.map { shortDayFormatter.string(from: $0) } ?? missing
    }

    /// "21 Sep 2026"
    static func day(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .omitted) ?? missing
    }

    /// "21 Sep 2026 at 21:13", for scans and cleanups.
    static func dayAndTime(_ date: Date) -> String {
        dayAndTimeFormatter.string(from: date)
    }

    /// For Homebrew's sentences. Not `dayAndTime`: in German one writes "21.09.2026", the other "21. Sept. 2026".
    static func inlineDayAndTime(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private static let shortDayFormatter = formatter(date: .short, time: .none)
    private static let dayAndTimeFormatter = formatter(date: .medium, time: .short)

    private static func formatter(date: DateFormatter.Style, time: DateFormatter.Style) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateStyle = date
        formatter.timeStyle = time
        return formatter
    }
}
