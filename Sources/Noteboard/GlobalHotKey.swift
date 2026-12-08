import AppKit
import Carbon
import NoteboardCore

/// 어느 앱에 있든 눌리는 전역 단축키. Carbon RegisterEventHotKey 를 쓰므로 손쉬운 사용 권한이 필요 없다.
/// 단축키 하나에 객체 하나. 눌린 키의 번호(id)가 자기 것이 아니면 다음 처리기로 넘긴다.
final class GlobalHotKey {
    var onPress: (() -> Void)?
    private let id: UInt32
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    init(id: UInt32 = 1) {
        self.id = id
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            let me = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            var pressed = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            guard status == noErr, pressed.signature == GlobalHotKey.signature, pressed.id == me.id else {
                return OSStatus(eventNotHandledErr)
            }
            DispatchQueue.main.async { me.onPress?() }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventType,
                            Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
    }

    deinit {
        unregister()
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }

    /// 등록에 실패하면(다른 앱이 이미 쓰는 조합 등) false.
    @discardableResult
    func register(_ shortcut: Shortcut) -> Bool {
        unregister()
        var mods: UInt32 = 0
        if shortcut.command { mods |= UInt32(cmdKey) }
        if shortcut.option { mods |= UInt32(optionKey) }
        if shortcut.control { mods |= UInt32(controlKey) }
        if shortcut.shift { mods |= UInt32(shiftKey) }
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), mods, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr {
            hotKeyRef = nil
            return false
        }
        return true
    }

    private static let signature = OSType(0x4E54_4244) // 'NTBD'

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }
}
