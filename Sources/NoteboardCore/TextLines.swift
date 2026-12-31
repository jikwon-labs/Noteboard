import Foundation

/// 줄바꿈(`\n`) 자리를 빠르게 찾는다. 글자를 하나씩 묻는 대신 뭉텅이로 복사해서 본다.
enum TextLines {
    /// `range` 안의 줄바꿈 바로 뒤 위치들(= 새 줄이 시작하는 곳).
    static func startsAfterNewlines(in text: NSString, _ range: NSRange) -> [Int] {
        var out: [Int] = []
        forEachNewline(in: text, range) { out.append($0 + 1) }
        return out
    }

    static func newlineCount(in text: NSString, _ range: NSRange) -> Int {
        var count = 0
        forEachNewline(in: text, range) { _ in count += 1 }
        return count
    }

    /// 같은 기호(`` ` `` 또는 `~`)가 세 번 이상 이어지기 시작하는 자리들. 글을 한 번만 훑는다.
    static func fenceMarks(in text: NSString) -> [Int] {
        var out: [Int] = []
        var run = 0
        var previous: unichar = 0
        forEachUnit(in: text, NSRange(location: 0, length: text.length)) { at, c in
            guard c == 96 || c == 126 else { run = 0; return }
            run = run > 0 && c == previous ? run + 1 : 1
            previous = c
            if run == 3 { out.append(at - 2) }
        }
        return out
    }

    /// NSString 이 줄 끝으로 보는 글자.
    static func endsLine(_ c: unichar) -> Bool { c == 10 || c == 13 || c == 0x85 || c == 0x2028 || c == 0x2029 }

    /// 정규식의 `\s` 와 같은 공백.
    static func isSpace(_ c: unichar) -> Bool {
        switch c {
        case 9...13, 32, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: return true
        default: return false
        }
    }

    private static func forEachNewline(in text: NSString, _ range: NSRange, _ body: (Int) -> Void) {
        forEachUnit(in: text, range) { at, c in if c == 10 { body(at) } }
    }

    @inline(__always)
    private static func forEachUnit(in text: NSString, _ range: NSRange, _ body: (Int, unichar) -> Void) {
        var at = range.location
        let end = min(NSMaxRange(range), text.length)
        withUnsafeTemporaryAllocation(of: unichar.self, capacity: 2048) { buffer in
            guard let base = buffer.baseAddress else { return }
            while at < end {
                let n = min(buffer.count, end - at)
                text.getCharacters(base, range: NSRange(location: at, length: n))
                for i in 0..<n { body(at + i, base[i]) }
                at += n
            }
        }
    }
}

/// 줄 하나를 훑어 "이 정규식은 볼 필요도 없다" 를 미리 가려낸다. 보통 글은 대부분 여기서 걸러져 정규식을 안 돌린다.
/// 확실하지 않으면(한글 아닌 비ASCII 글자로 시작하는 줄 등) 늘 "볼 필요가 있다" 고 답한다.
struct LineScan {
    private(set) var hasBacktick = false
    private(set) var hasBracket = false
    private(set) var hasStar = false
    private(set) var hasUnderscore = false
    private(set) var hasTilde = false
    private(set) var hasHash = false
    private(set) var hasPipe = false
    /// 앞쪽 공백을 뺀 첫 글자(UTF-8 바이트). 공백뿐이거나 비었으면 0.
    private var first: UInt8 = 0
    private var unsure = false

    init(_ line: String) {
        var second: UInt8 = 0
        for c in line.utf8 {
            if first == 0 {
                if c != 32, !(9...13).contains(c) { first = c }
            } else if second == 0 {
                second = c
            }
            switch c {
            case 96: hasBacktick = true
            case 91: hasBracket = true
            case 42: hasStar = true
            case 95: hasUnderscore = true
            case 126: hasTilde = true
            case 35: hasHash = true
            case 124: hasPipe = true
            default: break
            }
        }
        // 한글 음절(U+AC00~D7A3)은 첫 바이트가 EA(둘째 B0 이상)~ED. 그 밖의 비ASCII 글자는 공백이나 숫자일 수 있다.
        let hangul = (0xEB...0xED).contains(first) || (first == 0xEA && second >= 0xB0)
        unsure = first >= 0x80 && !hangul
    }

    private func starts(_ body: (UInt8) -> Bool) -> Bool { unsure || body(first) }

    var mayBeFence: Bool { starts { $0 == 96 || $0 == 126 } }
    var mayBeHeading: Bool { starts { $0 == 35 } }
    var mayBeRule: Bool { starts { $0 == 45 || $0 == 42 || $0 == 95 } }
    var mayBeQuote: Bool { starts { $0 == 62 } }
    var mayBeBullet: Bool { starts { $0 == 45 || $0 == 42 || $0 == 43 } }
    var mayBeOrdered: Bool { starts { (48...57).contains($0) } }
    var mayBeLettered: Bool { starts { (97...122).contains($0) } }
}

/// 줄마다 시작하는 글자 위치(UTF-16). 글을 고칠 때마다 전체를 다시 훑지 않고 고친 곳만 바꾼다.
public struct LineIndex: Equatable, Sendable {
    /// 첫 줄은 늘 0. 빈 글도 한 줄이다.
    public private(set) var starts: [Int] = [0]

    public init() {}

    public init(_ text: NSString) {
        starts += TextLines.startsAfterNewlines(in: text, NSRange(location: 0, length: text.length))
    }

    public var count: Int { starts.count }

    /// 글이 바뀐 뒤에 부른다. `edited` 는 바뀐 뒤 글 기준 범위, `delta` 는 길이 변화, `text` 는 바뀐 뒤의 글.
    public mutating func update(edited: NSRange, delta: Int, in text: NSString) {
        let oldEnd = NSMaxRange(edited) - delta
        // 지워진 줄바꿈이 만들던 줄: 시작 위치가 (edited.location, oldEnd] 안에 있다.
        let low = firstIndex(after: edited.location)
        let high = firstIndex(after: oldEnd)
        if delta != 0 { for i in high..<starts.count { starts[i] += delta } }
        starts.replaceSubrange(low..<high, with: TextLines.startsAfterNewlines(in: text, edited))
    }

    /// `location` 이 있는 줄(0 부터).
    public func line(at location: Int) -> Int { max(0, firstIndex(after: location) - 1) }

    /// 시작 위치가 `location` 보다 큰 첫 줄.
    private func firstIndex(after location: Int) -> Int {
        var lo = 0
        var hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid] <= location { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
