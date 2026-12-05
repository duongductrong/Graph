import Foundation

extension Date {
    /// "30.09.25" short style used in the reference history panel.
    var shortGraphDate: String {
        let f = DateFormatter(); f.dateFormat = "dd.MM.yy"; return f.string(from: self)
    }
    /// "3 Sep 2019 23:27"
    var graphDateTime: String {
        let f = DateFormatter(); f.dateFormat = "d MMM yyyy HH:mm"; return f.string(from: self)
    }
    /// "23. September 2025 at 19:55"
    var longGraphDate: String {
        let f = DateFormatter(); f.dateFormat = "d. MMMM yyyy 'at' HH:mm"; return f.string(from: self)
    }
    /// Compact relative age for dense gutters and reflog rows (e.g. "now", "5m", "3h", "4d", "2w", "3mo", "1y").
    func compactRelativeDate(relativeTo now: Date = .now) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(self)))
        if seconds < 60 { return "now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        if days < 14 { return "\(days)d" }
        let weeks = days / 7
        if days < 60 { return "\(weeks)w" }
        let months = days / 30
        if days < 365 { return "\(months)mo" }
        let years = days / 365
        return "\(years)y"
    }
}
