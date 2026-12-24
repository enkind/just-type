import Carbon
import Foundation

/// Only layouts that type exactly what the model's key map says may be treated as supported,
/// and switching must pick a source the user has enabled. Reads layout data; selects nothing.
func layoutTest(model: ModelFiles) -> String {
    var out: [String] = []
    func check(_ name: String, _ ok: Bool, _ info: String = "") { out.append("\(ok ? "OK  " : "FAIL") \(name)\(ok ? "" : " " + info)") }
    let us = "com.apple.keylayout.US", abc = "com.apple.keylayout.ABC", bds = "com.apple.keylayout.Bulgarian"

    // what Apple's own layout data types for each key, against the model's table
    func mismatches(_ id: String, _ L: Int) -> [String]? {
        guard let s = (TISCreateInputSourceList([kTISPropertyInputSourceID as String: id] as CFDictionary, true)?
                .takeRetainedValue() as? [TISInputSource])?.first,
              let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw in
            let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            return (0..<Keys.codesByKey.count * 2).compactMap { k in
                var dead: UInt32 = 0, n = 0
                var c = [UniChar](repeating: 0, count: 8)
                // ANSI keyboard type 40, so the result doesn't depend on the attached keyboard
                UCKeyTranslate(layout, Keys.codesByKey[k / 2], UInt16(kUCKeyActionDown), k % 2 == 1 ? 2 : 0, 40, 0, &dead, 8, &n, &c)
                let got = String(utf16CodeUnits: c, count: n)
                return dead == 0 && got == model.render[L][k] ? nil : "\(model.keys[k / 2])\(k % 2 == 1 ? "+shift" : ""): «\(got)» not «\(model.render[L][k])»"
            }
        }
    }
    for L in [EN, BG] {
        for id in LAYOUT_IDS[L] {
            let d = mismatches(id, L)
            // the model's Bulgarian table leaves the unshifted backquote key blank
            let bad = d?.filter { !(L == BG && $0.hasPrefix("`:")) }
            check("\(id) types what the model expects", bad?.isEmpty == true, "\(bad ?? ["layout not found"])")
        }
    }
    for id in ["com.apple.keylayout.Bulgarian-Phonetic", "com.apple.keylayout.German", "com.apple.keylayout.British",
               "com.apple.keylayout.NewZealand",               "com.apple.keylayout.Russian", "com.apple.inputmethod.SCIM.ITABC", ""] {
        check("unsupported: \(id.isEmpty ? "(empty)" : id)", Layout.classify(id) == nil)
    }
    check("ABC user goes back to ABC", Layout.pick(EN, enabled: [abc, bds], last: nil) == abc)
    check("last used English layout wins", Layout.pick(EN, enabled: [us, abc, bds], last: abc) == abc)
    check("a removed layout is not picked", Layout.pick(EN, enabled: [us, bds], last: abc) == us)
    check("no Bulgarian enabled: nothing to pick", Layout.pick(BG, enabled: [us, abc], last: bds) == nil)
    return "layouts:\n   " + out.joined(separator: "\n   ")
}
