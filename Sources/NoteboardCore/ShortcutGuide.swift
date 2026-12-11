import Foundation

/// ⌘/ 단축키 보기 창에 띄울 목록. 설정에서 바꿀 수 있는 단축키는 지금 값으로 채운다.
public enum ShortcutGuide {
    public struct Row: Equatable, Sendable {
        public var title: String
        public var keys: String
    }

    public struct Section: Equatable, Sendable {
        public var title: String
        public var rows: [Row]
    }

    public static let showGuideKeys = "⌘/"
    /// 설정에서 바꿀 수 없는 단축키 중 제목 표시줄 버튼에도 쓰는 것.
    public static let drawingKeys = "⌘D"
    public static let formatKeys = "⇧⌘M"

    /// 버튼에 마우스를 올리면 뜨는 말풍선 글: `미리보기 (⇧⌘P)`.
    public static func tip(_ title: String, keys: String) -> String {
        "\(title) (\(keys))"
    }

    public static func sections(current: (ShortcutAction) -> Shortcut) -> [Section] {
        func key(_ action: ShortcutAction) -> String { current(action).display }
        return [
            Section(title: "어디서든", rows: [
                Row(title: "새 노트", keys: key(.newNote)),
                Row(title: "노트 창 모두 앞으로", keys: key(.bringAllToFront)),
            ]),
            Section(title: "노트", rows: [
                Row(title: "새 노트 · 새 그림", keys: "⌘N · ⇧⌘N"),
                Row(title: "노트 빠르게 열기", keys: "⌘O"),
                Row(title: "노트 검색", keys: "⇧⌘F"),
                Row(title: "복사하고 닫기", keys: "⌘↩"),
                Row(title: "다른 노트에 붙이고 닫기", keys: "⇧⌘↩"),
                Row(title: "닫기", keys: "⌘W · ⎋"),
            ]),
            Section(title: "탭 · 창", rows: [
                Row(title: "새 탭", keys: "⌘T"),
                Row(title: "다음 탭 · 이전 탭", keys: "⌃⇥ · ⌃⇧⇥"),
                Row(title: "그 번째 탭 · 마지막 탭", keys: "⌘1~8 · ⌘9"),
                Row(title: "사이드바", keys: key(.toggleSidebar)),
                Row(title: "항상 위에", keys: key(.toggleFloating)),
                Row(title: "글자 크게 · 작게 · 기본", keys: "⌘+ · ⌘- · ⌘0"),
            ]),
            Section(title: "편집", rows: [
                Row(title: "체크리스트", keys: "⇧⌘L"),
                Row(title: "MD 미리보기", keys: key(.togglePreview)),
                Row(title: "마크다운 · 텍스트 바꾸기", keys: formatKeys),
                Row(title: "찾기 · 찾아 바꾸기", keys: "⌘F · ⌥⌘F"),
                Row(title: "서식 없이 붙여넣기", keys: "⌥⇧⌘V"),
                Row(title: "그림판", keys: drawingKeys),
            ]),
            Section(title: "목록", rows: [
                Row(title: "다음 항목 · 빈 항목이면 목록 끝", keys: "↩"),
                Row(title: "들여쓰기 · 내어쓰기", keys: "⇥ · ⇧⇥"),
            ]),
            Section(title: "그림판", rows: [
                Row(title: "지우개", keys: "E"),
                Row(title: "펜 색", keys: "1~5"),
                Row(title: "처음 위치로", keys: "0"),
            ]),
            Section(title: "도움말", rows: [
                Row(title: "단축키 보기", keys: showGuideKeys),
            ]),
        ]
    }
}
