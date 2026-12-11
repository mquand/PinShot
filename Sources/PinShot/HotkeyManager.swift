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
        UInt16(kVK_Space): "Space", UInt16(kVK_Return): "↩", UInt16(kVK_Tab): "⇥"
    ]

    static func keyName(for keyCode: UInt16) -> String {
        keyMap[keyCode] ?? "#\(keyCode)"
    }
}

@MainActor
final class HotkeyManager: ObservableObject {
    @Published var clipboardShortcut: KeyShortcut {
        didSet {
            save(clipboardShortcut, key: "hotkey.clipboard")
            if didStart { registerHotKeys() }
        }
    }
    @Published var screenshotShortcut: KeyShortcut {
        didSet {
            save(screenshotShortcut, key: "hotkey.screenshot")
            if didStart { registerHotKeys() }
        }
    }
    @Published var fullscreenShortcut: KeyShortcut {
        didSet {
            save(fullscreenShortcut, key: "hotkey.fullscreen")
            if didStart { registerHotKeys() }
        }
    }

    var isRecording = false

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private var didStart = false
    private var onClipboard: (() -> Void)?
    private var onScreenshot: (() -> Void)?
    private var onFullscreen: (() -> Void)?

    // 'PNSH'
    private static let signature: OSType = 0x504E5348

    init() {
        clipboardShortcut = Self.load(key: "hotkey.clipboard") ?? .defaultClipboard
        screenshotShortcut = Self.load(key: "hotkey.screenshot") ?? .defaultScreenshot
        fullscreenShortcut = Self.load(key: "hotkey.fullscreen") ?? .defaultFullscreen
    }

    func start(
        onClipboard: @escaping () -> Void,
        onScreenshot: @escaping () -> Void,
        onFullscreen: @escaping () -> Void
    ) {
        self.onClipboard = onClipboard
        self.onScreenshot = onScreenshot
        self.onFullscreen = onFullscreen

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
        clipboardShortcut = .defaultClipboard
        screenshotShortcut = .defaultScreenshot
        fullscreenShortcut = .defaultFullscreen
    }

    func fire(id: UInt32) {
        guard !isRecording else { return }
        switch id {
        case 1: onClipboard?()
        case 2: onScreenshot?()
        case 3: onFullscreen?()
        default: break
        }
    }

    private func registerHotKeys() {
        unregisterHotKeys()

        let shortcuts: [(UInt32, KeyShortcut)] = [
            (1, clipboardShortcut),
            (2, screenshotShortcut),
            (3, fullscreenShortcut)
        ]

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
            }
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
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        recording = true
        hotkeys.isRecording = true
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
            guard !mods.isEmpty else { return nil }
            shortcut = KeyShortcut(keyCode: event.keyCode, modifiers: mods)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        hotkeys.isRecording = false
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }
}
