import Foundation

/// 노트 포맷. 파일 확장자가 곧 포맷이다.
public enum NoteFormat: String, CaseIterable, Codable, Sendable {
    case markdown
    case plainText
    /// 그림판으로 그린 그림. PNG 파일 하나가 노트 하나다.
    case drawing

    public var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .plainText: return "txt"
        case .drawing: return "png"
        }
    }

    /// 제목 표시줄 버튼에 쓰는 짧은 이름.
    public var badge: String {
        switch self {
        case .markdown: return "MD"
        case .plainText: return "TXT"
        case .drawing: return "PNG"
        }
    }

    public var displayName: String {
        switch self {
        case .markdown: return "마크다운"
        case .plainText: return "텍스트"
        case .drawing: return "그림"
        }
    }

    /// 글로 쓰는 노트인지(그림이 아닌지).
    public var isText: Bool { self != .drawing }

    /// MD ↔ TXT. 그림은 바꾸지 않는다.
    public var toggled: NoteFormat {
        switch self {
        case .markdown: return .plainText
        case .plainText: return .markdown
        case .drawing: return .drawing
        }
    }

    public init?(fileExtension ext: String) {
        switch ext.lowercased() {
        case "md", "markdown": self = .markdown
        case "txt", "text": self = .plainText
        case "png": self = .drawing
        default: return nil
        }
    }
}
