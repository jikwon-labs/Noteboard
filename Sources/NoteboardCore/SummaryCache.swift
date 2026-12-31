import Foundation

/// 파일이 그대로면 지난번에 읽은 노트 요약을 다시 쓴다. 노트 하나를 저장할 때마다 모든 노트를 다시 읽지 않게 한다.
/// 파일이 바뀌었는지는 내용이든 확장 속성(고정·북마크)이든 바뀌면 달라지는 상태 변경 시각(ctime)과 크기로 본다.
public final class SummaryCache {
    struct Stamp: Equatable {
        var inode: UInt64
        var size: Int64
        var modified: timespecValue
        var changed: timespecValue

        struct timespecValue: Equatable {
            var seconds: Int
            var nanoseconds: Int
            init(_ t: timespec) { seconds = t.tv_sec; nanoseconds = t.tv_nsec }
        }

        /// 보통 파일이 아니면(폴더, 심볼릭 링크, 없는 파일) nil.
        init?(_ url: URL) {
            var info = stat()
            let ok = url.withUnsafeFileSystemRepresentation { path in path.map { lstat($0, &info) == 0 } ?? false }
            guard ok, info.st_mode & S_IFMT == S_IFREG else { return nil }
            inode = info.st_ino
            size = info.st_size
            modified = .init(info.st_mtimespec)
            changed = .init(info.st_ctimespec)
        }
    }

    struct Entry {
        var stamp: Stamp
        /// 붙은 그림(`이름.png`)의 상태. 없으면 nil.
        var drawing: Stamp?
        var summary: NoteSummary
        /// 읽은 시각(초). 시각을 초 단위로만 적는 디스크에서 읽은 직후 또 바뀐 것을 놓치지 않으려고 본다.
        var readAt: Int
    }

    private var entries: [String: Entry] = [:]
    /// 이번에 새로 읽은 노트 수(시험용).
    public private(set) var lastReadCount = 0

    public init() {}

    /// 그대로인 노트는 적어 둔 요약을, 바뀐 노트는 `read` 로 새로 읽은 요약을 돌려준다. 목록에서 빠진 노트는 잊는다.
    func summaries(for urls: [URL], drawing: (URL) -> URL?, read: (URL) -> (NoteSummary, complete: Bool)?) -> [NoteSummary] {
        var next: [String: Entry] = [:]
        next.reserveCapacity(urls.count)
        var out: [NoteSummary] = []
        out.reserveCapacity(urls.count)
        lastReadCount = 0
        for url in urls {
            let key = url.path
            guard let stamp = Stamp(url) else { continue }
            let attached = drawing(url).flatMap(Stamp.init)
            if let old = entries[key], old.stamp == stamp, old.drawing == attached,
               max(stamp.changed.seconds, attached?.changed.seconds ?? 0) < old.readAt - 1 {
                next[key] = old
                out.append(old.summary)
                continue
            }
            lastReadCount += 1
            let now = Int(Date().timeIntervalSince1970)
            guard let (summary, complete) = read(url) else { continue }
            // 못 읽은 노트(권한 등)는 다음에 다시 읽어 본다.
            if complete { next[key] = Entry(stamp: stamp, drawing: attached, summary: summary, readAt: now) }
            out.append(summary)
        }
        entries = next
        return out
    }
}
