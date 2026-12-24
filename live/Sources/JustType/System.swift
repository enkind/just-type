import AppKit
import Carbon
import CoreGraphics

/// Input sources that type exactly what the model's key map says, by layout, preferred first.
/// The English ones are identical on all 94 key outputs; anything else (Bulgarian Phonetic,
/// German, British, New Zealand with its macron key, ...) types other characters, so JustType must stay out of its way.
let LAYOUT_IDS = [
    ["US", "ABC", "USExtended", "Australian", "Canadian"].map { "com.apple.keylayout." + $0 },
    ["com.apple.keylayout.Bulgarian"],
]
/// Events we inject carry a tag: a JustType prefix + our pid. Our own tag counts as an
/// acknowledgement; another JustType instance's tag is passed through untouched.
let TAG_PREFIX: Int64 = 0x4A55_5354 << 32
let MAGIC: Int64 = TAG_PREFIX | Int64(getpid())
func isJustTypeTag(_ v: Int64) -> Bool { v & ~0xFFFF_FFFF == TAG_PREFIX }

enum Layout {
    /// EN, BG, or nil for a layout JustType doesn't know.
    static func classify(_ id: String) -> Int? { LAYOUT_IDS.firstIndex { $0.contains(id) } }

    /// The enabled input source to switch to for layout `L`: the one used last, else the first
    /// known one. nil when none is enabled (macOS can't select a source that isn't).
    static func pick(_ L: Int, enabled: Set<String>, last: String?) -> String? {
        if let last, enabled.contains(last), classify(last) == L { return last }
        return LAYOUT_IDS[L].first { enabled.contains($0) }
    }

    private static var last: [String?] = [nil, nil]

    static func onMain<T>(_ f: () -> T) -> T { Thread.isMainThread ? f() : DispatchQueue.main.sync(execute: f) }

    private static func id(_ s: TISInputSource) -> String? {
        TISGetInputSourceProperty(s, kTISPropertyInputSourceID).map {
            Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
        }
    }

    private static func enabledSources() -> [String: TISInputSource] {
        let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        return Dictionary(list.compactMap { s in id(s).map { ($0, s) } }, uniquingKeysWith: { a, _ in a })
    }

    static func _current() -> Int? {
        guard let id = id(TISCopyCurrentKeyboardInputSource().takeRetainedValue()), let L = classify(id) else { return nil }
        last[L] = id
        return L
    }

    /// both layouts are enabled in System Settings, so a fix can switch either way
    static func pairEnabled() -> Bool {
        let e = Set(enabledSources().keys)
        return [EN, BG].allSatisfy { pick($0, enabled: e, last: nil) != nil }
    }

    /// main thread only; false when the switch didn't happen
    @discardableResult
    static func _select(_ L: Int) -> Bool {
        if _current() == L { return true }
        let e = enabledSources()
        guard let id = pick(L, enabled: Set(e.keys), last: last[L]), let s = e[id] else { return false }
        return TISSelectInputSource(s) == noErr
    }

    static func select(_ L: Int) { onMain { _ = _select(L) } }
}

enum Inject {
    static let src = CGEventSource(stateID: .privateState)

    static func backspaces(_ n: Int) {
        for _ in 0..<n { key(51) }
    }

    static func key(_ vk: CGKeyCode, flags: CGEventFlags = [], magic: Bool = true, source: CGEventSource? = nil) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source ?? src, virtualKey: vk, keyDown: down)!
            e.flags = flags
            if magic { e.setIntegerValueField(.eventSourceUserData, value: MAGIC) }
            e.post(tap: .cghidEventTap)
        }
    }

    @discardableResult
    static func text(_ s: String) -> Int {
        let u = Array(s.utf16)
        var i = 0, posted = 0
        while i < u.count {
            let chunk = Array(u[i..<min(i + 16, u.count)])
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)!
                e.flags = []
                chunk.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress) }
                e.setIntegerValueField(.eventSourceUserData, value: MAGIC)
                e.post(tap: .cghidEventTap)
            }
            i += 16
            posted += 1
        }
        return posted
    }
}

func log(_ s: String, to path: String?, sync: Bool = false) {
    guard let path else { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); return }
    let line = (s + "\n").data(using: .utf8)!
    if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(line); if sync { h.synchronizeFile() }; h.closeFile() }
    else { FileManager.default.createFile(atPath: path, contents: line) }
}

func permissions(prompt: Bool) -> String {
    if prompt {
        _ = CGRequestListenEventAccess()
        _ = CGRequestPostEventAccess()
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    return "accessibility=\(AXIsProcessTrusted()) input_monitoring=\(CGPreflightListenEventAccess()) post=\(CGPreflightPostEventAccess())"
}
