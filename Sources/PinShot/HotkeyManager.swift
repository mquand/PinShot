import AppKit
import Carbon
import SwiftUI

struct KeyShortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiersRaw: UInt

    var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiersRaw)
            .intersection([.control, .option, .shift, .command])
    }

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiersRaw = modifiers.intersection([.control, .option, .shift, .command]).rawValue
    }

    var displayString: String {
        var result = ""
        let m = modifiers
        if m.contains(.control) { result += "⌃" }
        if m.contains(.option) { result += "⌥" }
        if m.contains(.shift) { result += "⇧" }
        if m.contains(.command) { result += "⌘" }
        result += Self.keyName(for: keyCode)
        return result
    }

    static let defaultClipboard = KeyShortcut(keyCode: UInt16(kVK_ANSI_V), modifiers: [.option])
    static let defaultScreenshot = KeyShortcut(keyCode: UInt16(kVK_ANSI_S), modifiers: [.option, .shift])
    static let defaultFullscreen = KeyShortcut(keyCode: UInt16(kVK_ANSI_F), modifiers: [.option, .shift])
    static let defaultTemporary = KeyShortcut(keyCode: UInt16(kVK_ANSI_S), modifiers: [.control, .option, .shift])

    private static let keyMap: [UInt16: String] = [
        UInt16(kVK_ANSI_A): "A", UInt16(kVK_ANSI_B): "B", UInt16(kVK_ANSI_C): "C",
        UInt16(kVK_ANSI_D): "D", UInt16(kVK_ANSI_E): "E", UInt16(kVK_ANSI_F): "F",
        UInt16(kVK_ANSI_G): "G", UInt16(kVK_ANSI_H): "H", UInt16(kVK_ANSI_I): "I",
        UInt16(kVK_ANSI_J): "J", UInt16(kVK_ANSI_K): "K", UInt16(kVK_ANSI_L): "L",
        UInt16(kVK_ANSI_M): "M", UInt16(kVK_ANSI_N): "N", UInt16(kVK_ANSI_O): "O",
        UInt16(kVK_ANSI_P): "P", UInt16(kVK_ANSI_Q): "Q", UInt16(kVK_ANSI_R): "R",
        UInt16(kVK_ANSI_S): "S", UInt16(kVK_ANSI_T): "T", UInt16(kVK_ANSI_U): "U",
        UInt16(kVK_ANSI_V): "V", UInt16(kVK_ANSI_W): "W", UInt16(kVK_ANSI_X): "X",
        UInt16(kVK_ANSI_Y): "Y", UInt16(kVK_ANSI_Z): "Z",
        UInt16(kVK_ANSI_0): "0", UInt16(kVK_ANSI_1): "1", UInt16(kVK_ANSI_2): "2",
        UInt16(kVK_ANSI_3): "3", UInt16(kVK_ANSI_4): "4", UInt16(kVK_ANSI_5): "5",
        UInt16(kVK_ANSI_6): "6", UInt16(kVK_ANSI_7): "7", UInt16(kVK_ANSI_8): "8",
        UInt16(kVK_ANSI_9): "9",
        UInt16(kVK_Space): "Space", UInt16(kVK_Return): "↩", UInt16(kVK_Tab): "⇥",
        UInt16(kVK_F1): "F1", UInt16(kVK_F2): "F2", UInt16(kVK_F3): "F3",
        UInt16(kVK_F4): "F4", UInt16(kVK_F5): "F5", UInt16(kVK_F6): "F6",
        UInt16(kVK_F7): "F7", UInt16(kVK_F8): "F8", UInt16(kVK_F9): "F9",
        UInt16(kVK_F10): "F10", UInt16(kVK_F11): "F11", UInt16(kVK_F12): "F12",
        UInt16(kVK_F13): "F13", UInt16(kVK_F14): "F14", UInt16(kVK_F15): "F15",
        UInt16(kVK_F16): "F16", UInt16(kVK_F17): "F17", UInt16(kVK_F18): "F18",
        UInt16(kVK_F19): "F19", UInt16(kVK_F20): "F20"
    ]

    static func keyName(for keyCode: UInt16) -> String {
        keyMap[keyCode] ?? "#\(keyCode)"
    }
}

@MainActor
final class HotkeyManager: ObservableObject {
    @Published var clipboardShortcut: KeyShortcut {
        didSet {
            guard !isReverting else { return }
            save(clipboardShortcut, key: "hotkey.clipboard")
            if didStart { reregister(changedId: 1) }
        }
    }
    @Published var screenshotShortcut: KeyShortcut {
        didSet {
            guard !isReverting else { return }
            save(screenshotShortcut, key: "hotkey.screenshot")
            if didStart { reregister(changedId: 2) }
        }
    }
    @Published var fullscreenShortcut: KeyShortcut {
        didSet {
            guard !isReverting else { return }
            save(fullscreenShortcut, key: "hotkey.fullscreen")
            if didStart { reregister(changedId: 3) }
        }
    }
    @Published var temporaryShortcut: KeyShortcut {
        didSet {
            guard !isReverting else { return }
            save(temporaryShortcut, key: "hotkey.temporary")
            if didStart { reregister(changedId: 4) }
        }
    }

    /// Non-nil when the last shortcut change could not be registered, so the
    /// settings screen can explain why the recording was rejected.
    @Published var registrationError: String?

    var isRecording = false

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var appliedShortcuts: [UInt32: KeyShortcut] = [:]
    private var eventHandler: EventHandlerRef?
    private var didStart = false
    private var isReverting = false
    private var onClipboard: (() -> Void)?
    private var onScreenshot: (() -> Void)?
    private var onFullscreen: (() -> Void)?
    private var onTemporary: (() -> Void)?

    // 'PNSH'
    private static let signature: OSType = 0x504E5348

    init() {
        clipboardShortcut = Self.load(key: "hotkey.clipboard") ?? .defaultClipboard
        screenshotShortcut = Self.load(key: "hotkey.screenshot") ?? .defaultScreenshot
        fullscreenShortcut = Self.load(key: "hotkey.fullscreen") ?? .defaultFullscreen
        temporaryShortcut = Self.load(key: "hotkey.temporary") ?? .defaultTemporary
    }

    func start(
        onClipboard: @escaping () -> Void,
        onScreenshot: @escaping () -> Void,
        onFullscreen: @escaping () -> Void,
        onTemporary: @escaping () -> Void
    ) {
        self.onClipboard = onClipboard
        self.onScreenshot = onScreenshot
        self.onFullscreen = onFullscreen
        self.onTemporary = onTemporary

        guard !didStart else { return }
        didStart = true

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return noErr }
                let id = hotKeyID.id
                Task { @MainActor in
                    Unmanaged<HotkeyManager>.fromOpaque(userData)
                        .takeUnretainedValue()
                        .fire(id: id)
                }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )

        registerHotKeys()
    }

    func resetDefaults() {
        isReverting = false
        clipboardShortcut = .defaultClipboard
        screenshotShortcut = .defaultScreenshot
        fullscreenShortcut = .defaultFullscreen
        temporaryShortcut = .defaultTemporary
        registrationError = nil
    }

    /// Called by the shortcut recorder: hotkeys must be unregistered while
    /// recording, otherwise Carbon eats the key combo before the app sees it.
    func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        registrationError = nil
        unregisterHotKeys()
    }

    func endRecording() {
        guard isRecording else { return }
        isRecording = false
        if didStart { registerHotKeys() }
    }

    func fire(id: UInt32) {
        guard !isRecording else { return }
        switch id {
        case 1: onClipboard?()
        case 2: onScreenshot?()
        case 3: onFullscreen?()
        case 4: onTemporary?()
        default: break
        }
    }

    @discardableResult
    private func registerHotKeys() -> Set<UInt32> {
        unregisterHotKeys()

        let shortcuts: [(UInt32, KeyShortcut)] = [
            (1, clipboardShortcut),
            (2, screenshotShortcut),
            (3, fullscreenShortcut),
            (4, temporaryShortcut)
        ]

        var failed = Set<UInt32>()
        for (id, shortcut) in shortcuts {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
            let status = RegisterEventHotKey(
                UInt32(shortcut.keyCode),
                Self.carbonModifiers(shortcut.modifiers),
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs.append(ref)
                appliedShortcuts[id] = shortcut
            } else {
                failed.insert(id)
            }
        }
        return failed
    }

    private func reregister(changedId: UInt32) {
        let attempted = shortcut(for: changedId)
        let failed = registerHotKeys()
        guard failed.contains(changedId), let previous = appliedShortcuts[changedId] else {
            registrationError = nil
            return
        }

        // The combo is taken by the system or by another PinShot action. Put the
        // previous shortcut back so the recorder never leaves a dead hotkey.
        isReverting = true
        switch changedId {
        case 1: clipboardShortcut = previous
        case 2: screenshotShortcut = previous
        case 3: fullscreenShortcut = previous
        case 4: temporaryShortcut = previous
        default: break
        }
        isReverting = false
        registerHotKeys()
        registrationError = String(format: L("settings.shortcut_unavailable"), attempted.displayString)
    }

    private func shortcut(for id: UInt32) -> KeyShortcut {
        switch id {
        case 2: return screenshotShortcut
        case 3: return fullscreenShortcut
        case 4: return temporaryShortcut
        default: return clipboardShortcut
        }
    }

    private func unregisterHotKeys() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }

    private static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option)  { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift)   { carbon |= UInt32(shiftKey) }
        return carbon
    }

    private func save(_ shortcut: KeyShortcut, key: String) {
        if let data = try? JSONEncoder().encode(shortcut) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func load(key: String) -> KeyShortcut? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(KeyShortcut.self, from: data)
    }
}

struct ShortcutRecorderButton: View {
    @Binding var shortcut: KeyShortcut
    @EnvironmentObject var hotkeys: HotkeyManager

    private static let functionKeys: Set<UInt16> = [
        UInt16(kVK_F1), UInt16(kVK_F2), UInt16(kVK_F3), UInt16(kVK_F4),
        UInt16(kVK_F5), UInt16(kVK_F6), UInt16(kVK_F7), UInt16(kVK_F8),
        UInt16(kVK_F9), UInt16(kVK_F10), UInt16(kVK_F11), UInt16(kVK_F12),
        UInt16(kVK_F13), UInt16(kVK_F14), UInt16(kVK_F15), UInt16(kVK_F16),
        UInt16(kVK_F17), UInt16(kVK_F18), UInt16(kVK_F19), UInt16(kVK_F20)
    ]

    @State private var recording = false
    @State private var localMonitor: Any?

    var body: some View {
        Button {
            if recording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            Text(recording ? L("shortcut.recording") : shortcut.displayString)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(recording ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.08))
                .foregroundStyle(recording ? Color.accentColor : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(L("settings.shortcut_hint"))
        .onDisappear { if recording { stopRecording() } }
    }

    private func startRecording() {
        recording = true
        hotkeys.beginRecording()
        NSApp.activate(ignoringOtherApps: true)

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Esc cancels without changing anything.
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }

            let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
            // Require a real modifier so plain typing never becomes a hotkey.
            // Function keys (F1–F20) are allowed on their own or with modifiers.
            let hasTrigger = !mods.intersection([.control, .option, .command]).isEmpty
                || Self.functionKeys.contains(event.keyCode)
            guard hasTrigger else { return nil }

            shortcut = KeyShortcut(keyCode: event.keyCode, modifiers: mods)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        hotkeys.endRecording()
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }
}
