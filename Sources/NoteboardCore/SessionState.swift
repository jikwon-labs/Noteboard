import CoreGraphics
import Foundation

/// 앱을 끌 때 열려 있던 창들. 다시 켤 때 그대로 연다(업데이트, 종료, 맥 재시동 모두).
/// 글은 담지 않고 파일 경로만 담는다.
public struct SessionState: Codable, Equatable, Sendable {
    /// 노트(탭) 하나의 상태.
    public struct Tab: Codable, Equatable, Sendable {
        public var cursor: Int
        public var previewing: Bool
        public var drawingVisible: Bool

        public init(cursor: Int = 0, previewing: Bool = false, drawingVisible: Bool = false) {
            self.cursor = cursor
            self.previewing = previewing
            self.drawingVisible = drawingVisible
        }
    }

    /// 노트 창 하나. 탭의 이름표는 노트 파일 경로다.
    public struct Window: Codable, Equatable, Sendable {
        public var frame: CGRect
        public var floating: Bool
        public var strip: TabStrip<String>
        public var tabs: [String: Tab]

        public init(frame: CGRect, floating: Bool, strip: TabStrip<String>, tabs: [String: Tab]) {
            self.frame = frame
            self.floating = floating
            self.strip = strip
            self.tabs = tabs
        }

        /// 열 수 있는 노트만 남긴다(그사이 지우거나 옮긴 파일은 뺀다). 남는 게 없으면 nil.
        public func keeping(_ canOpen: (String) -> Bool) -> Window? {
            var copy = self
            for path in strip.tabs where !canOpen(path) {
                copy.tabs[path] = nil
                if copy.strip.remove(path) == nil { return nil }
            }
            return copy
        }
    }

    /// 따로 뜬 그림 창 하나.
    public struct Drawing: Codable, Equatable, Sendable {
        public var path: String
        public var frame: CGRect
        public var floating: Bool

        public init(path: String, frame: CGRect, floating: Bool) {
            self.path = path
            self.frame = frame
            self.floating = floating
        }
    }

    /// 앞에 있는 창부터.
    public var windows: [Window]
    public var drawings: [Drawing]

    public init(windows: [Window] = [], drawings: [Drawing] = []) {
        self.windows = windows
        self.drawings = drawings
    }

    public var isEmpty: Bool { windows.isEmpty && drawings.isEmpty }
}
