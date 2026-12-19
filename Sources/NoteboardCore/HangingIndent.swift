import Foundation

/// 긴 줄이 자동 줄바꿈될 때 둘째 줄부터 맞출 자리.
/// 목록 항목은 기호 뒤 내용이 시작하는 곳, 들여 쓴 보통 줄은 들여쓰기 끝에 맞춘다.
public enum HangingIndent {
    /// 줄 앞머리(들여쓰기 + 목록 기호 + 체크 상자) 범위들. 앞머리가 없는 줄은 빠진다. NSString(UTF-16) 기준.
    public static func prefixes(in text: String) -> [NSRange] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range).filter { $0.length > 0 }
    }

    private static let regex = try! NSRegularExpression(
        pattern: #"^(?:[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[[ xX]\][ \t]+)?|[ \t]+(?:[a-z]{1,2}|[ivxlc]{1,7})[.)][ \t]+|[ \t]+)"#,
        options: [.anchorsMatchLines])
}
