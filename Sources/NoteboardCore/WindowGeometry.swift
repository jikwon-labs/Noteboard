import CoreGraphics

/// 노트 창 크기·위치 계산.
public enum WindowGeometry {
    public static let minimumSize = CGSize(width: 260, height: 140)
    public static let sidebarWidth: CGFloat = 220
    /// 사이드바를 끌어서 바꿀 수 있는 폭.
    public static let sidebarWidthRange: ClosedRange<CGFloat> = 160...480
    /// 그림판을 열면 창 안을 글과 나눠 쓴다(처음엔 반씩, 경계선을 끌어 바꾼다).
    /// 그림판은 도구 막대가 들어갈 폭, 글은 몇 글자는 보일 폭을 남긴다.
    public static let drawingMinimumWidth: CGFloat = 190
    public static let textMinimumWidthBesideDrawing: CGFloat = 120

    /// 경계선을 끌었을 때 그림판이 차지할 비율. `areaWidth` 는 글 + 그림판 전체 폭, `drawingWidth` 는 원하는 그림판 폭.
    public static func drawingRatio(drawingWidth: CGFloat, areaWidth: CGFloat) -> CGFloat {
        guard areaWidth > 0 else { return 0.5 }
        let maxWidth = max(drawingMinimumWidth, areaWidth - textMinimumWidthBesideDrawing)
        let clamped = min(max(drawingWidth, drawingMinimumWidth), maxWidth)
        return min(max(clamped / areaWidth, 0.1), 0.9)
    }
    public static let cascadeStep: CGFloat = 22

    /// 끌어서 정한 사이드바 폭을 허용 범위로 자르고 반올림한다.
    public static func clampedSidebarWidth(_ width: CGFloat) -> CGFloat {
        min(max(width, sidebarWidthRange.lowerBound), sidebarWidthRange.upperBound).rounded()
    }

    /// 기본 크기: 화면 가로 1/4 × 세로 1/4.
    public static func defaultSize(screenFrame: CGRect) -> CGSize {
        CGSize(width: max(minimumSize.width, (screenFrame.width / 4).rounded(.down)),
               height: max(minimumSize.height, (screenFrame.height / 4).rounded(.down)))
    }

    /// 화면 크기를 넘지 않게 줄인다(외장 모니터에서 저장한 크기를 맥북 화면에 띄울 때).
    public static func clamped(_ size: CGSize, to visibleFrame: CGRect) -> CGSize {
        CGSize(width: min(max(size.width, minimumSize.width), visibleFrame.width),
               height: min(max(size.height, minimumSize.height), visibleFrame.height))
    }

    /// 새 창의 왼쪽 아래 꼭짓점. 화면 가운데에 두고, 같은 자리에 이미 창이 있으면 오른쪽 아래로 비켜 놓는다.
    /// (AppKit 좌표: y 가 위로 커진다.)
    public static func origin(for size: CGSize, in visibleFrame: CGRect, occupied: [CGPoint]) -> CGPoint {
        let center = CGPoint(x: (visibleFrame.midX - size.width / 2).rounded(),
                             y: (visibleFrame.midY - size.height / 2).rounded())
        var candidate = center
        var tries = 0
        while occupied.contains(where: { abs($0.x - candidate.x) < 2 && abs($0.y - candidate.y) < 2 }), tries < 50 {
            candidate.x += cascadeStep
            candidate.y -= cascadeStep
            // 화면 밖으로 나가면 처음 자리 근처로 되돌아간다.
            if candidate.x + size.width > visibleFrame.maxX || candidate.y < visibleFrame.minY {
                candidate = CGPoint(x: center.x + CGFloat(tries % 5) * 4, y: center.y + CGFloat(tries % 5) * 4)
            }
            tries += 1
        }
        return candidate
    }

    /// 저장해 둔 창 자리를 지금 모니터에 맞춘다. 제목 표시줄을 잡을 수 있으면 그대로 두고,
    /// 화면 밖이면(모니터를 뺐을 때 등) 가장 많이 겹치는 화면, 없으면 첫 화면 안으로 옮긴다.
    public static func restoredFrame(_ frame: CGRect, visibleFrames: [CGRect]) -> CGRect {
        let bar = CGRect(x: frame.minX, y: frame.maxY - 28, width: frame.width, height: 28)
        let reachable = visibleFrames.contains {
            let part = $0.intersection(bar)
            return !part.isNull && part.width >= 80 && part.height >= 14
        }
        if reachable { return frame }
        func overlap(_ screen: CGRect) -> CGFloat {
            let part = screen.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        guard var screen = visibleFrames.first else { return frame }
        for other in visibleFrames.dropFirst() where overlap(other) > overlap(screen) { screen = other }
        let size = clamped(frame.size, to: screen)
        return CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - size.width),
                      y: min(max(frame.minY, screen.minY), screen.maxY - size.height),
                      width: size.width, height: size.height)
    }
}
