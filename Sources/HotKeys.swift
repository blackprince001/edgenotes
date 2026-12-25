import Carbon.HIToolbox
import Foundation

/// System-wide shortcuts through the Carbon hotkey API, which needs no Accessibility permission.
enum HotKeys {
    static var handlers: [UInt32: () -> Void] = [:]
    static var releaseHandlers: [UInt32: () -> Void] = [:]
    static var refs: [EventHotKeyRef?] = []

    static func install() {
        let specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let released = GetEventKind(event) == UInt32(kEventHotKeyReleased)
            (released ? HotKeys.releaseHandlers : HotKeys.handlers)[id.id]?()
            return noErr
        }, specs.count, specs, nil, nil)
    }

    /// `onRelease` runs when the keys come back up, for shortcuts that are held down.
    static func register(key: Int, modifiers: Int, onRelease: (() -> Void)? = nil, action: @escaping () -> Void) {
        let id = UInt32(handlers.count + 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers),
                                         EventHotKeyID(signature: OSType(0x45444E54), id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("EdgeNotes: hotkey \(key) not registered (\(status))") }
        handlers[id] = action
        releaseHandlers[id] = onRelease
        refs.append(ref)
    }
}
