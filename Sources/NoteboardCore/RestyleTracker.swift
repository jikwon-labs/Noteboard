import Foundation

/// 글을 고칠 때마다 다시 꾸밀 범위를 정한다. 전체를 다시 칠하면 긴 노트에서 모든 줄의 자리를 다시 계산해 입력이 느려진다.
/// 줄의 꾸밈은 그 줄의 글과 "코드 블록 안인지" 로만 정해지므로, 보통은 고친 문단만 칠하면 된다.
/// 코드 블록이 열리거나 닫혀서 아래 줄들의 안팎이 뒤집히면 고친 곳부터 끝까지 칠한다.
public struct RestyleTracker {
    /// 고쳤지만 아직 칠하지 않은 범위(한글 조합 중에 미룬 것 포함). 지금 글 기준.
    private var pending: NSRange?
    /// 마지막으로 칠했을 때의 글.
    private var styledText: NSString = ""
    /// 마지막으로 칠했을 때 글 끝이 코드 블록 안이었는지.
    private var endsInFence = false

    public init() {}

    /// 글이 바뀔 때마다 부른다. `edited` 는 바뀐 뒤 글 기준 범위, `delta` 는 길이 변화.
    public mutating func recordEdit(_ edited: NSRange, delta: Int) {
        guard let old = pending else {
            pending = edited
            return
        }
        // 미뤄 둔 범위의 끝을 이번 편집만큼 옮긴 뒤 합친다.
        let oldEditEnd = NSMaxRange(edited) - delta
        let end = NSMaxRange(old) >= oldEditEnd ? NSMaxRange(old) + delta : NSMaxRange(edited)
        let start = min(old.location, edited.location)
        pending = NSRange(location: start, length: max(end, NSMaxRange(edited)) - start)
    }

    /// 다시 칠할 문단들과, 그 첫 줄이 코드 블록 안인지. 부르고 나면 미뤄 둔 범위는 비워진다.
    /// `tracksFences` 는 일반 텍스트처럼 코드 블록이 없는 포맷에서 끈다.
    public mutating func takeRange(in text: String, tracksFences: Bool) -> (range: NSRange, inFence: Bool) {
        let ns = text as NSString
        let before = styledText
        styledText = ns
        let edited = pending ?? NSRange(location: 0, length: ns.length)
        pending = nil
        let start = min(edited.location, ns.length)
        let end = min(NSMaxRange(edited), ns.length)
        var range = ns.paragraphRange(for: NSRange(location: start, length: end - start))
        // 줄바꿈을 넣어 갈라진 뒷줄은 글이 그대로여도 새 줄이라 같이 칠한다.
        // 원래도 줄 맨 앞이던 자리면 넣지 않는다. AppKit 은 글자 하나를 쳐도 바뀐 범위를 문단 끝까지로 알릴 때가 있는데,
        // 그때마다 다음 문단까지 칠하면 그 아래 줄 자리를 모두 다시 계산한다.
        if end == NSMaxRange(range), end < ns.length,
           !Self.isParagraphStart(end - (ns.length - before.length), in: before) {
            range = NSUnionRange(range, ns.paragraphRange(for: NSRange(location: end, length: 0)))
        }
        guard tracksFences else {
            endsInFence = false
            return (range, false)
        }
        let fences = MarkdownHighlighter.fenceLineStarts(in: text)
        let nowEndsInFence = fences.count % 2 == 1
        if nowEndsInFence != endsInFence { range.length = ns.length - range.location }
        endsInFence = nowEndsInFence
        return (range, fences.prefix { $0 < range.location }.count % 2 == 1)
    }

    private static func isParagraphStart(_ index: Int, in text: NSString) -> Bool {
        guard index >= 0, index <= text.length else { return false }
        return text.paragraphRange(for: NSRange(location: index, length: 0)).location == index
    }

    /// 전체를 다시 칠할 때 부른다.
    public mutating func reset() {
        pending = nil
    }
}
