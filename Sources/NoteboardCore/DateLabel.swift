import Foundation

/// 사이드바 날짜 표시와 날짜 검색용 글.
/// DateFormatter 는 만드는 데 오래 걸려서(검색 한 글자마다 노트 하나에 20개씩 만들게 된다) 쓰지 않고, 날짜에서 숫자를 뽑아 직접 쓴다.
public enum DateLabel {
    private static let weekdays = ["일요일", "월요일", "화요일", "수요일", "목요일", "금요일", "토요일"]

    /// `now` 가 같은 여러 날짜를 표시할 때 한 번만 계산해 두는 것.
    struct Reference {
        let calendar: Calendar
        private let year: Int
        private let today: DateInterval?
        private let yesterday: DateInterval?

        init(now: Date, calendar: Calendar) {
            self.calendar = calendar
            year = calendar.component(.year, from: now)
            today = calendar.dateInterval(of: .day, for: now)
            yesterday = calendar.date(byAdding: .day, value: -1, to: now).flatMap { calendar.dateInterval(of: .day, for: $0) }
        }

        func isToday(_ date: Date) -> Bool { Self.contains(today, date) }

        /// DateInterval.contains 는 끝(다음 날 0시)까지 포함해서 직접 비교한다.
        private static func contains(_ day: DateInterval?, _ date: Date) -> Bool {
            guard let day else { return false }
            return date >= day.start && date < day.end
        }

        func short(_ date: Date) -> String {
            let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            return short(date, c)
        }

        private func short(_ date: Date, _ c: DateComponents) -> String {
            if isToday(date) { return "오늘 \(pad(c.hour)):\(pad(c.minute))" }
            if Self.contains(yesterday, date) { return "어제" }
            if c.year == year { return "\(pad(c.month)).\(pad(c.day))" }
            return "\(pad(c.year, 4)).\(pad(c.month)).\(pad(c.day))"
        }

        func searchText(_ date: Date) -> String {
            let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
            let (y, mm, dd) = (pad(c.year, 4), pad(c.month), pad(c.day))
            let (m, d) = (c.month ?? 0, c.day ?? 0)
            var text = "\(short(date, c)) \(y).\(mm).\(dd) \(y)-\(mm)-\(dd) \(y)/\(mm)/\(dd) \(m).\(d) \(m)/\(d) \(mm)/\(dd) \(m)월 \(d)일 \(y)년 \(m)월 \(d)일"
            if let weekday = c.weekday, DateLabel.weekdays.indices.contains(weekday - 1) { text += " " + DateLabel.weekdays[weekday - 1] }
            if isToday(date) { text += " 오늘" }
            return text
        }

        private func pad(_ value: Int?, _ width: Int = 2) -> String {
            let digits = String(value ?? 0)
            return digits.count >= width ? digits : String(repeating: "0", count: width - digits.count) + digits
        }
    }

    /// 날짜 검색용 글에 나올 수 있는 글자. 다른 글자가 섞인 검색어는 날짜와 맞을 수 없다.
    static let searchCharacters = Set<Character>("0123456789.-/: 년월일오늘어제요화수목금토")

    /// 오늘이면 `오늘 14:32`, 어제면 `어제`, 올해면 `11.14`, 그 전이면 `2025.11.14`.
    public static func short(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        Reference(now: now, calendar: calendar).short(date)
    }

    /// 검색에 걸리게 할 날짜 표기 여러 개를 한 줄로 이은 것.
    /// `11.14`, `11/14`, `2026-11-14`, `11월 14일`, `11월`, `오늘`·`어제` 등으로 찾을 수 있다.
    public static func searchText(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        Reference(now: now, calendar: calendar).searchText(date)
    }
}
