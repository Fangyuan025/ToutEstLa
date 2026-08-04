import Carbon
import AppKit

/// Global hotkey ⌥Space: summon/hide the main window from anywhere (matching
/// Everything's summon hotkey). Carbon RegisterEventHotKey requires no
/// accessibility permission.
final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let callback: () -> Void

    init(callback: @escaping () -> Void) {
        self.callback = callback
        register()
    }

    private func register() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(GetEventDispatcherTarget(), { _, _, userData -> OSStatus in
            guard let userData = userData else { return noErr }
            let me = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { me.callback() }
            return noErr
        }, 1, &eventType, selfPtr, &handlerRef)

        let hotKeyID = EventHotKeyID(signature: OSType(0x544C_4131), id: 1)   // 'TLA1'
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), hotKeyID,
                            GetEventDispatcherTarget(), 0, &hotKeyRef)
    }

    deinit {
        if let h = hotKeyRef { UnregisterEventHotKey(h) }
        if let h = handlerRef { RemoveEventHandler(h) }
    }
}
