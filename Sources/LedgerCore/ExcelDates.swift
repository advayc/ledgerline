import Foundation

/// Excel worksheet dates, independent of the host's timezone and daylight
/// saving changes. The 1900 system includes Excel's compatibility day 60.
struct ExcelDate: Equatable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    private static func daysToJanuary(_ year: Int) -> Int {
        let n = year - 1
        return n * 365 + n / 4 - n / 100 + n / 400
    }
    private static func firstDay(_ year: Int) -> Int {
        daysToJanuary(year) - daysToJanuary(1900) + (year > 1900 ? 2 : 1)
    }
    private static func days(_ year: Int, _ month: Int) -> Int {
        if month == 2 {
            return year == 1900 || (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28
        }
        return [4, 6, 9, 11].contains(month) ? 30 : 31
    }
    init?(serial: Double, base1904: Bool) {
        guard serial.isFinite, serial >= (base1904 ? 0.0 : 1.0), serial < 2_958_466 else { return nil }
        let absolute = Int(serial) + (base1904 ? 1462 : 0)
        guard absolute < Self.firstDay(10000) else { return nil }
        var a = 1900
        var b = 10000
        while b - a > 1 {
            let mid = (a + b) / 2
            if Self.firstDay(mid) <= absolute { a = mid } else { b = mid }
        }
        var days = absolute - Self.firstDay(a) + 1
        var month = 1
        while days > Self.days(a, month) {
            days -= Self.days(a, month)
            month += 1
        }
        self.year = a
        self.month = month
        self.day = days
    }
    private static func normalized(_ year: Int, _ month: Int) -> (Int, Int)? {
        guard (0...9999).contains(year), (-120000...120000).contains(month) else { return nil }
        let total = year * 12 + month - 1
        guard total >= 1900 * 12, total < 10000 * 12 else { return nil }
        return (total / 12, total % 12 + 1)
    }
    static func serial(year: Int, month: Int, day: Int, base1904: Bool) -> Int? {
        guard (0...9999).contains(year), (-3_000_000...3_000_000).contains(day),
            let (y, m) = normalized(year < 1900 ? year + 1900 : year, month)
        else { return nil }
        var date = firstDay(y) + day - 1
        for i in 1..<m { date += days(y, i) }
        guard date >= (base1904 ? 1462 : 1), date < firstDay(10000) else { return nil }
        return date - (base1904 ? 1462 : 0)
    }
    func shifted(months: Int, toEnd: Bool, base1904: Bool) -> Int? {
        guard (-120000...120000).contains(months), let (y, m) = Self.normalized(year, month + months) else {
            return nil
        }
        let end = Self.days(y, m)
        return Self.serial(year: y, month: m, day: toEnd ? end : min(end, day), base1904: base1904)
    }
}

extension Workbook {
    // A date-formatted heading can be stored as a five-digit Excel number.
    // Require a neighbouring annual date with the same month before treating
    // a numeric cell as a fiscal-year heading.
    func dateHeaderYear(_ ref: Ref) -> Int? {
        guard let n = self[ref].value.number, n >= 10_000, n <= 110_000, n.rounded() == n,
            let date = ExcelDate(serial: n, base1904: date1904)
        else { return nil }
        for offset in [-1, 1] {
            if let adjacent = self[ref.offset(0, offset)].value.number,
                (365...366).contains(abs(adjacent - n)), adjacent.rounded() == adjacent,
                let next = ExcelDate(serial: adjacent, base1904: date1904), next.month == date.month,
                abs(next.year - date.year) == 1
            {
                return date.year
            }
        }
        return nil
    }
}
