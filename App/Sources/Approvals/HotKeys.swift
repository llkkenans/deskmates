import Carbon.HIToolbox
import DeskmatesCore
import os

/// System-wide hotkeys through Carbon `RegisterEventHotKey`: works while another app (the
/// terminal) is focused, and needs no Accessibility permission.
@MainActor
final class HotKeys {
    enum Action: UInt32, CaseIterable {
        case allowOldest = 1, denyOldest, toggleStudio

        var keyCode: Int {
            switch self {
            case .allowOldest: kVK_ANSI_Y
            case .denyOldest: kVK_ANSI_N
            case .toggleStudio: kVK_ANSI_J // not ⌥⌘D: that is macOS "Hide Dock"
            }
        }
    }

    private static var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var handlerRef: EventHandlerRef?
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "hotkeys")

    /// Releases every combination (Free Mode, or before re-registering).
    func invalidate() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        if let handlerRef { RemoveEventHandler(handlerRef) }
        handlerRef = nil
        Self.handlers.removeAll()
    }

    init(_ actions: [Action: () -> Void]) {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            // Carbon delivers hotkey events on the main thread.
            MainActor.assumeIsolated { HotKeys.handlers[id.id]?() }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec, nil, &handlerRef)

        let signature = OSType(0x444B_4D54) // "DKMT"
        for (action, handler) in actions {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(action.keyCode), UInt32(cmdKey | optionKey),
                                             EventHotKeyID(signature: signature, id: action.rawValue),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                Self.handlers[action.rawValue] = handler
            } else {
                // Another app owns the combination; the menu and the card still work.
                log.error("hotkey \(String(describing: action), privacy: .public) unavailable (\(status))")
            }
        }
    }
}
