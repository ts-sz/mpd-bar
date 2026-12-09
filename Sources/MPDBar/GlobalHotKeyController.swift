import Carbon.HIToolbox
import Combine
import Foundation
import MPDBarCore

/// Registers an optional system-wide keyboard shortcut via Carbon `RegisterEventHotKey`, which
/// works across spaces and fullscreen apps without requiring Accessibility / Input Monitoring TCC.
@MainActor
final class GlobalHotKeyController {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var currentSpec: HotKeySpec?
    private let onTrigger: @MainActor () -> Void
    private var cancellables = Set<AnyCancellable>()

    /// Four-char signature `'MPDB'`.
    private static let signature: OSType = 0x4D50_4442

    init(model: AppModel, onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
        installCarbonHandler()

        model.$config
            .receive(on: RunLoop.main)
            .sink { [weak self] cfg in
                self?.apply(cfg?.parsedHotKey)
            }
            .store(in: &cancellables)
    }

    func tearDown() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = handlerRef {
            RemoveEventHandler(handler)
            handlerRef = nil
        }
        currentSpec = nil
    }

    private func installCarbonHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hkID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            guard status == noErr, hkID.signature == GlobalHotKeyController.signature else {
                return OSStatus(eventNotHandledErr)
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    let controller = Unmanaged<GlobalHotKeyController>.fromOpaque(userData).takeUnretainedValue()
                    controller.onTrigger()
                }
            }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventSpec, selfPtr, &handlerRef)
    }

    func apply(_ spec: HotKeySpec?) {
        if spec == currentSpec { return }
        if let existing = hotKeyRef {
            UnregisterEventHotKey(existing)
            hotKeyRef = nil
        }
        currentSpec = spec
        guard let spec else { return }

        var mods: UInt32 = 0
        if spec.command { mods |= UInt32(cmdKey) }
        if spec.option { mods |= UInt32(optionKey) }
        if spec.control { mods |= UInt32(controlKey) }
        if spec.shift { mods |= UInt32(shiftKey) }

        let hkID = EventHotKeyID(signature: Self.signature, id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(spec.keyCode, mods, hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
        }
    }
}
