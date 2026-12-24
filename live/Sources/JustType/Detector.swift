import Foundation

let EN = 0, BG = 1

/// Physical key <-> key id, and per-layout rendering. Key id = keyIndex*2 + shift; space = 94.
final class Keys {
    let render: [[String]]
    let spaceId: Int
    var vkToKey: [UInt16: Int] = [:]
    let neutral: [Bool]

    init(_ m: ModelFiles) {
        render = m.render
        spaceId = m.keys.count * 2
        // ANSI virtual keycodes for the US keys in "`1234567890-=qwertyuiop[]\asdfghjkl;'zxcvbnm,./" order
        let order = Array("`1234567890-=qwertyuiop[]\\asdfghjkl;'zxcvbnm,./").map(String.init)
        let codes: [UInt16] = [50,18,19,20,21,23,22,26,28,25,29,27,24,12,13,14,15,17,16,32,34,31,35,33,30,42,0,1,2,3,5,4,38,40,37,41,39,6,7,8,9,11,45,46,43,47,44]
        for (i, name) in m.keys.enumerated() {
            if let j = order.firstIndex(of: name) { vkToKey[codes[j]] = i }
        }
        neutral = (0..<m.vocab).map { m.render[0][$0] == m.render[1][$0] }
    }

    static let codesByKey: [UInt16] = [50,18,19,20,21,23,22,26,28,25,29,27,24,12,13,14,15,17,16,32,34,31,35,33,30,42,0,1,2,3,5,4,38,40,37,41,39,6,7,8,9,11,45,46,43,47,44]

    func id(vk: UInt16, shift: Bool) -> Int? {
        if vk == 49 { return spaceId }
        guard let k = vkToKey[vk] else { return nil }
        return k * 2 + (shift ? 1 : 0)
    }

    func text(_ ids: [Int], _ lays: [Int]) -> String { zip(ids, lays).map { render[$1][$0] }.joined() }
    func text(_ ids: [Int], _ L: Int) -> String { ids.map { render[L][$0] }.joined() }
}

struct Config: Codable {
    var te: Float = 0.9       // fire at word end when P(wrong) >= te ...
    var teShort: Float = 0.95 // ... or >= teShort for words of 1-2 layout-dependent keys ("gg")
    var tm: Float = 0.995     // fire mid-word when P(wrong) >= tm ...
    var nmin: Int = 5         // ... and at least nmin layout-dependent keys typed
}

enum Action {
    case pass
    /// delete `delete` chars, insert `insert`, then switch to `layout`; the triggering key is swallowed.
    /// `original` is what the user's keys would have produced without the fix (for undo).
    case fix(delete: Int, insert: String, original: String, layout: Int, boundary: Bool)
}

/// The online policy; same logic as bench/model.py ModelTool.
final class Detector {
    let gru: KeyGRU, keys: Keys
    var cfg: Config
    var tokKeys: [Int] = [], tokLays: [Int] = []
    var fired = false
    var lastP: Float = 0.5
    /// longer tokens are never corrected (URLs, pasted junk): bounds per-key work and burst size
    static let maxToken = 40
    var overflow = false

    init(_ m: ModelFiles, cfg: Config) { gru = KeyGRU(m); keys = Keys(m); self.cfg = cfg }

    /// Forget everything, including the model's memory of earlier text. That memory leans the
    /// next words towards the language typed so far: after a few Bulgarian sentences it is enough
    /// to turn a correct "gg" into "жж".
    func reset() { gru.reset(); stale = false; breakToken() }
    /// The next word starts with a fresh memory (sentence ended, or the user paused). The word
    /// being typed keeps its context.
    func forgetAfterWord() { stale = true }
    private var stale = false
    func breakToken() { tokKeys = []; tokLays = []; fired = false; overflow = false }
    /// The word's first key was really typed on layout `L`.
    func relabelFirstKey(_ L: Int) { if tokKeys.count == 1 && !fired { tokLays[0] = L } }
    /// The word's first key never got here: leave the rest of it alone, a fix would be partial.
    func skipWord() { overflow = true }
    /// user undid the last fix: the current token (if the fix was mid-word) is back in `prev`
    func undo(prev: Int, boundary: Bool) {
        if !boundary { tokLays = tokLays.map { _ in prev } }
    }

    func backspace() { if !tokKeys.isEmpty { tokKeys.removeLast(); tokLays.removeLast() } }

    /// Emoticons typed from US muscle memory while the Bulgarian layout is on: ":D" comes out
    /// as "МА", ":)" as "М№". The model alone can't catch these (2-3 keys, and "ма" is a real
    /// word), so a whole token that is one of these in US rendering gets fixed in place,
    /// without switching layout. Repeats count too (":DDD", ":)))"). Left out on purpose:
    /// ":P" (= "МЗ", a common abbreviation), "^^" (= "==") and "D:" (= "АМ").
    static let emoticons: Set<String> = [
        ":)", ":(", ":D", ":p", ":o", ":O", ":/", ":|", ":*", ":3", ":S", ":]", ":'(",
        ":-)", ":-(", ":-D", ":-P", ":-p", ":-/", ":-*",
        ";)", ";(", ";D", ";P", ";p", ";-)", ";-D", ";-P",
        "xD", "XD", "<3", "=)", "=D", "=(", "8)",
        "^_^", "-_-", "o_O", "O_o", "o_o", "O_O", "T_T", ">_<",
    ]

    static func isEmoticon(_ s: String) -> Bool {
        guard let last = s.last else { return false }
        var t = Substring(s)
        while t.count > 2, t.last == last, t.dropLast().last == last { t = t.dropLast() }
        return emoticons.contains(String(t))
    }

    /// what the current token turns into if it is a mistyped emoticon, else nil
    private func emoticonFix(active: Int) -> (orig: String, ins: String)? {
        guard active == BG, !tokKeys.isEmpty, !fired, !overflow else { return nil }
        let orig = keys.text(tokKeys, tokLays), en = keys.text(tokKeys, EN)
        guard en != orig, Detector.isEmoticon(en), !Detector.isEmoticon(orig) else { return nil }
        return (orig, en)
    }

    /// Return/Enter ends the token too (":D" right before sending a chat message).
    /// Returns the fix to apply before the Return goes through, if any; either way the token ends
    /// and the next line starts fresh.
    func lineEnd(active: Int) -> (delete: Int, insert: String, original: String)? {
        defer { reset() }
        guard let f = emoticonFix(active: active) else { return nil }
        return (f.orig.count, f.ins, f.orig)
    }

    /// (Not asked for overflowed tokens: only their first keys are kept.)
    /// The just-finished word ends a sentence, read in the layout the model believes in. (Same
    /// rule as sentence_end in bench/model.py.)
    private func endsSentence(_ p: Float) -> Bool {
        let t = keys.text(tokKeys, p >= 0.5 ? BG : EN)
        guard let c = t.last(where: { !"\"')".contains($0) }) else { return false }
        return ".!?".contains(c)
    }

    func key(_ id: Int, active: Int) -> Action {
        if stale && tokKeys.isEmpty { reset() }
        let p = gru.step(id)
        lastP = p
        let pw = active == EN ? p : 1 - p
        if id == keys.spaceId {
            if !overflow && endsSentence(p) { forgetAfterWord() }
            defer { breakToken() }
            if let f = emoticonFix(active: active) {
                return .fix(delete: f.orig.count, insert: f.ins + " ", original: f.orig + " ", layout: active, boundary: true)
            }
            if tokKeys.isEmpty || fired || overflow { return .pass }
            let n = tokKeys.filter { !keys.neutral[$0] }.count
            if n == 0 || pw < (n <= 2 ? cfg.teShort : cfg.te) { return .pass }
            // an emoticon typed right (":D" on the US layout) is never "fixed" into the other layout
            if Detector.isEmoticon(keys.text(tokKeys, tokLays)) { return .pass }
            let orig = keys.text(tokKeys, tokLays)
            return .fix(delete: orig.count, insert: keys.text(tokKeys, 1 - active) + " ", original: orig + " ",
                        layout: 1 - active, boundary: true)
        }
        if overflow || tokKeys.count >= Detector.maxToken { overflow = true; return .pass }
        let del = keys.text(tokKeys, tokLays).count
        tokKeys.append(id); tokLays.append(active)
        let n = tokKeys.filter { !keys.neutral[$0] }.count
        if !fired && n >= cfg.nmin && pw >= cfg.tm
            && !Detector.isEmoticon(keys.text(tokKeys, tokLays)) && emoticonFix(active: active) == nil {
            fired = true
            let ins = keys.text(tokKeys, 1 - active)
            let orig = keys.text(tokKeys, tokLays)
            tokLays = tokLays.map { _ in 1 - active }
            return .fix(delete: del, insert: ins, original: orig, layout: 1 - active, boundary: false)
        }
        return .pass
    }
}
