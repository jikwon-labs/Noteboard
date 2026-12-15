import Foundation

/// 탭 묶음(크롬의 탭 그룹) 하나의 이름·색·접힘.
public struct TabGroupInfo: Equatable, Codable, Sendable {
    public var name: String
    /// 묶음 색 번호(0 ..< TabStrip.colorCount).
    public var color: Int
    public var collapsed: Bool

    public init(name: String = "", color: Int = 0, collapsed: Bool = false) {
        self.name = name
        self.color = color
        self.collapsed = collapsed
    }
}

/// 한 창 안의 탭 순서와 묶음 규칙. 화면과 무관하다.
/// - 같은 묶음의 탭은 언제나 붙어 있다.
/// - 고른 탭은 접힌 묶음 안에 있지 않다.
public struct TabStrip<ID: Hashable>: Equatable {
    public static var colorCount: Int { 8 }

    public private(set) var tabs: [ID]
    public private(set) var groupOf: [ID: Int] = [:]
    public private(set) var groups: [Int: TabGroupInfo] = [:]
    public private(set) var selected: ID
    private var nextGroupID = 1

    public init(_ first: ID) {
        tabs = [first]
        selected = first
    }

    /// 순서·묶음·고른 탭은 그대로 두고 탭의 이름표만 바꾼다(창 구성을 저장하고 되살릴 때). 새 이름표도 서로 달라야 한다.
    public func mapIDs<T: Hashable>(_ transform: (ID) -> T) -> TabStrip<T> {
        var out = TabStrip<T>(transform(selected))
        out.tabs = tabs.map(transform)
        for (id, group) in groupOf { out.groupOf[transform(id)] = group }
        out.groups = groups
        out.nextGroupID = nextGroupID
        return out
    }

    public func group(of id: ID) -> Int? { groupOf[id] }

    public func isVisible(_ id: ID) -> Bool {
        guard let g = groupOf[id] else { return true }
        return groups[g]?.collapsed != true
    }

    /// 화면에 보이는 탭(접힌 묶음의 탭은 빠진다).
    public var visibleTabs: [ID] { tabs.filter(isVisible) }

    public func tabs(in group: Int) -> [ID] { tabs.filter { groupOf[$0] == group } }

    // MARK: - 탭 추가·고르기·닫기

    /// 새 탭은 맨 끝에, 묶음 밖에 붙는다(크롬의 ⌘T).
    public mutating func append(_ id: ID, select: Bool = true) {
        guard !tabs.contains(id) else { return }
        tabs.append(id)
        if select { self.select(id) }
    }

    /// 접힌 묶음의 탭을 고르면 그 묶음을 편다.
    public mutating func select(_ id: ID) {
        guard tabs.contains(id) else { return }
        if let g = groupOf[id] { groups[g]?.collapsed = false }
        selected = id
    }

    /// 탭을 뺀다. 고른 탭을 빼면 오른쪽(없으면 왼쪽)의 보이는 탭을 고른다. 남은 탭이 없으면 nil.
    @discardableResult
    public mutating func remove(_ id: ID) -> ID? {
        guard let index = tabs.firstIndex(of: id) else { return selected }
        if id == selected {
            let after = tabs[(index + 1)...].first { $0 != id && isVisible($0) }
            let before = tabs[..<index].last { isVisible($0) }
            let fallback = tabs.first { $0 != id }
            if let next = after ?? before ?? fallback { select(next) }
        }
        tabs.remove(at: index)
        if let g = groupOf.removeValue(forKey: id), tabs(in: g).isEmpty { groups[g] = nil }
        return tabs.isEmpty ? nil : selected
    }

    /// 고른 탭에서 오른쪽(+1)이나 왼쪽(-1)의 보이는 탭. 끝에서는 반대쪽으로 돈다.
    public func neighbor(_ step: Int) -> ID {
        let visible = visibleTabs
        guard let i = visible.firstIndex(of: selected), !visible.isEmpty else { return selected }
        return visible[(i + step + visible.count) % visible.count]
    }

    /// ⌘1~⌘8 은 보이는 탭의 그 번째, ⌘9 는 마지막 보이는 탭(크롬과 같다). 그 번째 탭이 없으면 nil.
    public func tab(number: Int) -> ID? {
        let visible = visibleTabs
        guard number >= 1, !visible.isEmpty else { return nil }
        if number == 9 { return visible.last }
        return number <= visible.count ? visible[number - 1] : nil
    }

    // MARK: - 순서 바꾸기

    /// 탭을 index 자리로 옮긴다(옮긴 뒤 배열에서의 자리). 다른 묶음 한가운데로 들어가면 그 묶음에 들어가고,
    /// 자기 묶음에서 떨어지면 묶음에서 빠진다.
    public mutating func move(_ id: ID, to index: Int) {
        guard let from = tabs.firstIndex(of: id) else { return }
        tabs.remove(at: from)
        let to = max(0, min(index, tabs.count))
        tabs.insert(id, at: to)
        let left = to > 0 ? groupOf[tabs[to - 1]] : nil
        let right = to + 1 < tabs.count ? groupOf[tabs[to + 1]] : nil
        let own = groupOf[id]
        if let left, left == right {
            setGroup(id, left)
        } else if let own, own == left || own == right {
            // 자기 묶음 가장자리에 그대로 붙어 있다.
        } else {
            setGroup(id, nil)
        }
    }

    // MARK: - 묶음

    /// 탭을 새 묶음에 넣는다. 다른 묶음 안에 있었으면 그 묶음 바로 뒤로 빼낸 뒤 묶는다. 새 묶음 번호를 돌려준다.
    @discardableResult
    public mutating func addToNewGroup(_ id: ID, name: String = "") -> Int {
        if groupOf[id] != nil { removeFromGroup(id) }
        let g = nextGroupID
        nextGroupID += 1
        groups[g] = TabGroupInfo(name: name, color: nextColor())
        groupOf[id] = g
        return g
    }

    /// 탭을 이미 있는 묶음의 끝으로 옮겨 넣는다.
    public mutating func addToGroup(_ id: ID, _ group: Int) {
        guard groups[group] != nil, tabs.contains(id), groupOf[id] != group else { return }
        let old = groupOf[id]
        tabs.removeAll { $0 == id }
        let end = (tabs.lastIndex { groupOf[$0] == group } ?? tabs.count - 1) + 1
        tabs.insert(id, at: end)
        groupOf[id] = group
        if let old, tabs(in: old).isEmpty { groups[old] = nil }
        if groups[group]?.collapsed == true, id == selected { groups[group]?.collapsed = false }
    }

    /// 탭을 묶음에서 빼서 그 묶음 바로 뒤에 둔다.
    public mutating func removeFromGroup(_ id: ID) {
        guard let g = groupOf[id], let from = tabs.firstIndex(of: id) else { return }
        tabs.remove(at: from)
        let at = (tabs.lastIndex { groupOf[$0] == g }).map { $0 + 1 } ?? from
        tabs.insert(id, at: min(at, tabs.count))
        setGroup(id, nil)
    }

    /// 끌어다 놓은 탭의 묶음을 정한다(nil 이면 묶음 밖). 묶음끼리 붙어 있어야 하는 규칙은 지킨다:
    /// 그 묶음 옆에 있지 않으면 묶음 끝으로 옮겨 넣고, 자기 묶음 한가운데서 빠지면 묶음 바로 뒤로 옮긴다.
    public mutating func assign(_ id: ID, to group: Int?) {
        guard let index = tabs.firstIndex(of: id), groupOf[id] != group else { return }
        let left = index > 0 ? groupOf[tabs[index - 1]] : nil
        let right = index + 1 < tabs.count ? groupOf[tabs[index + 1]] : nil
        guard let group else {
            if let own = groupOf[id], left == own, right == own { removeFromGroup(id) } else { setGroup(id, nil) }
            return
        }
        guard groups[group] != nil else { return }
        if left == group || right == group || tabs(in: group).isEmpty {
            // 다른 묶음 한가운데에 있으면(양옆이 그 묶음) 빠져나올 수 없으니 묶음 끝으로 옮긴다.
            if let own = groupOf[id], left == own, right == own { addToGroup(id, group) } else { setGroup(id, group) }
        } else {
            addToGroup(id, group)
        }
    }

    /// 묶음을 푼다(탭은 그 자리에 남는다).
    public mutating func ungroup(_ group: Int) {
        for id in tabs where groupOf[id] == group { groupOf[id] = nil }
        groups[group] = nil
    }

    /// 묶음을 접거나 편다. 고른 탭이 그 묶음 안에 있으면 묶음 밖의 가장 가까운 탭을 고른다.
    /// 묶음 밖에 탭이 없으면 접지 않고 false.
    @discardableResult
    public mutating func toggleCollapsed(_ group: Int) -> Bool {
        guard var info = groups[group] else { return false }
        if info.collapsed {
            info.collapsed = false
            groups[group] = info
            return true
        }
        if groupOf[selected] == group {
            let members = Set(tabs(in: group))
            guard let index = tabs.firstIndex(of: selected) else { return false }
            let snapshot = self
            let outside = tabs.map { !members.contains($0) && snapshot.isVisible($0) }
            let after = (index..<tabs.count).first { outside[$0] }
            let before = (0..<index).last { outside[$0] }
            guard let pick = after ?? before else { return false }
            let next = tabs[pick]
            selected = next
        }
        info.collapsed = true
        groups[group] = info
        return true
    }

    public mutating func rename(_ group: Int, to name: String) {
        groups[group]?.name = name
    }

    public mutating func setColor(_ group: Int, _ color: Int) {
        groups[group]?.color = ((color % Self.colorCount) + Self.colorCount) % Self.colorCount
    }

    private mutating func setGroup(_ id: ID, _ group: Int?) {
        let old = groupOf[id]
        groupOf[id] = group
        if let old, old != group, tabs(in: old).isEmpty { groups[old] = nil }
    }

    /// 아직 안 쓴 색부터, 다 쓰면 묶음 수만큼 돌아가며.
    private func nextColor() -> Int {
        let used = Set(groups.values.map(\.color))
        return (0..<Self.colorCount).first { !used.contains($0) } ?? groups.count % Self.colorCount
    }
}

extension TabStrip: Codable where ID: Codable {}
extension TabStrip: Sendable where ID: Sendable {}
