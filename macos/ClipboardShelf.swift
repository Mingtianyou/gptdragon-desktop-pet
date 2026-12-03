import AppKit
import Carbon
import ImageIO
import UniformTypeIdentifiers

enum ClipboardShelfItem {
    case image(Data)
    case text(String)

    static func read(_ pasteboard: NSPasteboard) -> ClipboardShelfItem? {
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        guard let types = pasteboard.types, !types.contains(concealed) else { return nil }
        for type in [NSPasteboard.PasteboardType.png, .tiff] where types.contains(type) {
            if let data = pasteboard.data(forType: type), !data.isEmpty { return .image(data) }
        }
        guard !types.contains(.fileURL), let text = pasteboard.string(forType: .string), !text.isEmpty else {
            return nil
        }
        return .text(text)
    }

    func write(to folder: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        switch self {
        case .text(let text):
            let file = folder.appendingPathComponent("剪贴板文字-\(stamp).txt")
            try Data(text.utf8).write(to: file, options: .atomic)
            return file
        case .image(let data):
            let file = folder.appendingPathComponent("剪贴板图片-\(stamp).png")
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if CGImageSourceGetType(source) as String? == UTType.png.identifier,
               CGImageSourceGetStatus(source) == .statusComplete {
                try data.write(to: file, options: .atomic)
            } else {
                guard CGImageSourceGetStatus(source) == .statusComplete,
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                      let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                CGImageDestinationAddImage(output, image, nil)
                guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
            }
            return file
        }
    }
}

struct ClipboardShelfShortcut: Codable, Equatable {
    let key: UInt32
    let modifiers: UInt32
    let name: String

    static let standard = Self(key: UInt32(kVK_ANSI_J), modifiers: UInt32(controlKey | cmdKey), name: "J")
    private static let storageKey = "clipboardShelfShortcut"
    private static let enabledKey = "clipboardShelfShortcutEnabled"

    static func load(from defaults: UserDefaults = .standard) -> Self? {
        guard defaults.object(forKey: enabledKey) as? Bool != false else { return nil }
        let saved = defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
        return saved ?? standard
    }

    static func save(_ shortcut: Self?, to defaults: UserDefaults = .standard) {
        defaults.set(shortcut != nil, forKey: enabledKey)
        if let shortcut, let encoded = try? JSONEncoder().encode(shortcut) { defaults.set(encoded, forKey: storageKey) }
    }

    var display: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .compactMap { modifiers & UInt32($0.0) == 0 ? nil : $0.1 }.joined() + name
    }

    static func capture(_ event: NSEvent) -> Self? {
        let flags = event.modifierFlags
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        guard modifiers & UInt32(controlKey | cmdKey) != 0 else { return nil }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        let raw = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? ""
        let character = raw.uppercased()
        if event.keyCode == UInt16(kVK_Space) { return Self(key: UInt32(event.keyCode), modifiers: modifiers, name: "空格") }
        guard character.count == 1, character.unicodeScalars.allSatisfy({ $0.isASCII && (33...126).contains($0.value) }) else {
            return nil
        }
        return Self(key: UInt32(event.keyCode), modifiers: modifiers, name: character)
    }
}

final class ClipboardShelfHotKey {
    private static let signature: OSType = 0x47505443
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var activeID: UInt32 = 0
    private(set) var shortcut: ClipboardShelfShortcut?
    var perform: (() -> Void)?

    func set(_ next: ClipboardShelfShortcut?) -> Bool {
        if shortcut == next { return true }
        guard let next else {
            if let registration { UnregisterEventHotKey(registration) }
            registration = nil
            shortcut = nil
            return true
        }

        let target = GetApplicationEventTarget()
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
            let code = InstallEventHandler(target, { _, event, reference in
                guard let event, let reference else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<ClipboardShelfHotKey>.fromOpaque(reference).takeUnretainedValue()
                var hotKey = EventHotKeyID()
                guard GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &hotKey) == noErr,
                      hotKey.signature == ClipboardShelfHotKey.signature,
                      hotKey.id == owner.activeID, owner.registration != nil else {
                    return OSStatus(eventNotHandledErr)
                }
                owner.perform?()
                return noErr
            }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard code == noErr else { return false }
        }

        let nextID = activeID &+ 1
        var candidate: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: nextID)
        let code = RegisterEventHotKey(next.key, next.modifiers, id, target, UInt32(kEventHotKeyExclusive), &candidate)
        guard code == noErr, let candidate else { return false }
        if let registration { UnregisterEventHotKey(registration) }
        registration = candidate
        activeID = nextID
        shortcut = next
        return true
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }
}
