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
}
