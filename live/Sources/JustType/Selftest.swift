import CoreGraphics
import Foundation

/// Replays episodes through the real Engine with a fake OS that (a) delays layout switches
/// and (b) lets the user's next key arrive before our injected corrections. The final text
/// must match the Python simulator's prediction in every scenario.
final class FakeOS: Sink {
    let keys: Keys
    var actual = 0
    var pendingSelect: (L: Int, after: Int)?
    var lag = 0
    enum Ev { case user(vk: UInt16, flags: CGEventFlags, sel: Int?), back, text(String), repost }
    var queue: [Ev] = []
    var buf: [Character] = []

    init(keys: Keys) { self.keys = keys }
    func backspaces(_ n: Int) -> Int { for _ in 0..<n { queue.append(.back) }; return n }
    func text(_ s: String) -> Int { if s.isEmpty { return 0 }; queue.append(.text(s)); return 1 }
    func repost(vk: UInt16, flags: CGEventFlags) -> Int { queue.append(.repost); return 1 }
    func select(_ L: Int) { if lag == 0 { actual = L } else { pendingSelect = (L, lag) } }
    func current() -> Int { actual }

    func tick() {
        if let p = pendingSelect {
            if p.after <= 1 { actual = p.L; pendingSelect = nil } else { pendingSelect = (p.L, p.after - 1) }
        }
    }
}

func selftest(model: ModelFiles, cfg: Config, episodesPath: String, expectedPath: String) -> String {
    let eps = loadEpisodes(episodesPath)
    let expected = loadEpisodes(expectedPath)
    let exp = Dictionary(uniqueKeysWithValues: expected.map { ($0["id"] as! Int, $0) })
    var report: [String] = []
    for (lag, race, undoAll) in [(0, 0.0, false), (3, 0.0, false), (0, 0.8, false), (3, 0.8, false), (0, 0.0, true), (0, 0.8, true), (3, 0.8, true)] {
        var ok = 0, fails: [String] = []
        var rng = SystemRandomNumberGenerator()
        for ep in eps {
            let id = ep["id"] as! Int
            let fake = FakeOS(keys: Keys(model))
            fake.lag = lag
            let engine = Engine(det: Detector(model, cfg: cfg), sink: fake)
            var clock = Date(timeIntervalSince1970: 0)
            engine.now = { clock }
            var fixed = false
            engine.onFix = { o, _ in if o != "undo" { fixed = true } }
            fake.actual = ep["init"] as! Int
            let sel = ep["user_sel"] as! [String: Int]
            var user: [FakeOS.Ev] = (ep["keys"] as! [Int]).enumerated().map { i, k in
                let vk: UInt16 = k == 94 ? 49 : Keys.codesByKey[k / 2]
                return .user(vk: vk, flags: (k != 94 && k % 2 == 1) ? .maskShift : [], sel: sel[String(i)])
            }
            user.append(.user(vk: 49, flags: [], sel: nil))  // trailing space, like the live harness
            var ui = 0
            while ui < user.count || !fake.queue.isEmpty {
                if fake.queue.isEmpty { fake.queue.append(user[ui]); ui += 1; clock += 0.07 }
                let ev = fake.queue.removeFirst()
                fake.tick()
                switch ev {
                case let .user(vk, flags, s):
                    if let s { fake.actual = s; fake.pendingSelect = nil }
                    let before = fake.queue.count
                    fixed = false
                    if engine.handle(vk: vk, flags: flags) == .pass {
                        if vk == 51 { if !fake.buf.isEmpty { fake.buf.removeLast() } }
                        else if let k = fake.keys.id(vk: vk, shift: flags.contains(.maskShift)) {
                            fake.buf.append(contentsOf: fake.keys.render[fake.actual][k])
                        }
                    }
                    if undoAll && fixed {
                        fake.queue.insert(.user(vk: 6, flags: .maskCommand, sel: nil), at: before)
                    } else if fake.queue.count > before && ui < user.count && Double.random(in: 0..<1, using: &rng) < race {
                        fake.queue.insert(user[ui], at: before); ui += 1; clock += 0.03
                    }
                case .back: engine.ourEventSeen(); if !fake.buf.isEmpty { fake.buf.removeLast() }
                case let .text(s): engine.ourEventSeen(); fake.buf.append(contentsOf: s)
                case .repost: engine.ourEventSeen()
                }
            }
            let got = String(fake.buf).trimmingCharacters(in: .init(charactersIn: " "))
            let want = exp[id]![undoAll ? "base" : "justtype"] as! String
            if got == want { ok += 1 } else if fails.count < 3 { fails.append("#\(id) got «\(got.prefix(90))» want «\(want.prefix(90))»") }
        }
        report.append("lag=\(lag) race=\(race) undoAll=\(undoAll): \(ok)/\(eps.count) match" + (fails.isEmpty ? "" : "\n   " + fails.joined(separator: "\n   ")))
    }
    return report.joined(separator: "\n")
}

/// Safety tests: (1) a feedback loop where every injected event comes back as a fresh,
/// untagged user keystroke must trip the circuit breaker quickly with bounded output;
/// (2) a 200-key token without spaces must never cause a large delete/retype burst.
func safetyTest(model: ModelFiles, cfg: Config) -> String {
    var out: [String] = []
    // (1) feedback loop
    do {
        let fake = FakeOS(keys: Keys(model))
        let engine = Engine(det: Detector(model, cfg: cfg), sink: fake)
        var clock = Date(timeIntervalSince1970: 0)
        engine.now = { clock }
        fake.actual = EN
        // "също нали" typed on the US layout, i.e. wrong layout -> guaranteed fixes
        let start: [UInt16] = [34, 8, 16, 3, 49, 40, 3, 40, 11, 49]
        for vk in start { fake.queue.append(.user(vk: vk, flags: [], sel: nil)) }
        var injectedTotal = 0, delivered = 0
        while !fake.queue.isEmpty && delivered < 100_000 {
            let ev = fake.queue.removeFirst(); delivered += 1; clock += 0.005
            switch ev {
            case let .user(vk, flags, _): _ = engine.handle(vk: vk, flags: flags)
            case .back, .text, .repost:
                injectedTotal += 1
                // the hostile part: our own output comes back as a NEW untagged keystroke
                fake.queue.append(.user(vk: [34, 8, 16, 3, 49].randomElement()!, flags: [], sel: nil))
            }
        }
        out.append("feedback loop: tripped=\(engine.tripped) injected=\(injectedTotal) delivered=\(delivered) "
                   + (engine.tripped && injectedTotal < 400 && delivered < 100_000 ? "OK" : "FAIL"))
    }
    // (2) giant token
    do {
        let fake = FakeOS(keys: Keys(model))
        let engine = Engine(det: Detector(model, cfg: cfg), sink: fake)
        var clock = Date(timeIntervalSince1970: 0)
        engine.now = { clock }
        fake.actual = EN
        var maxBurst = 0
        let vks: [UInt16] = [34, 8, 16, 3, 40, 11, 2, 45, 31, 37]   // Bulgarian letters typed on US keys
        for i in 0..<200 {
            clock += 0.07
            let before = fake.queue.count
            _ = engine.handle(vk: vks[i % vks.count], flags: [])
            var burst = 0
            for e in fake.queue[before...] {
                switch e { case .back: burst += 1; case let .text(s): burst += s.count; default: break }
            }
            maxBurst = max(maxBurst, burst)
            fake.queue.removeAll()
        }
        out.append("giant token: max single burst = \(maxBurst) chars " + (maxBurst <= 2 * Detector.maxToken + 2 ? "OK" : "FAIL"))
    }
    return out.joined(separator: "\n")
}

/// Emoticons typed from US muscle memory on the Bulgarian layout get fixed in place (no layout
/// switch), at a space or right before Return; correct emoticons are never touched.
func emoticonTest(model: ModelFiles, cfg: Config) -> String {
    let keys = Keys(model)
    // type `us` as the physical US keys; "\n" = Return
    func run(_ us: String, layout: Int) -> (text: String, layout: Int, returnLast: Bool) {
        let fake = FakeOS(keys: keys)
        let engine = Engine(det: Detector(model, cfg: cfg), sink: fake)
        var clock = Date(timeIntervalSince1970: 0)
        engine.now = { clock }
        fake.actual = layout
        var lastWasReturn = false
        for ch in us {
            let s = String(ch)
            let (vk, shift): (UInt16, Bool)
            if s == " " { (vk, shift) = (49, false) }
            else if s == "\n" { (vk, shift) = (36, false) }
            else {
                let id = (0..<keys.spaceId).first { keys.render[EN][$0] == s }!
                (vk, shift) = (Keys.codesByKey[id / 2], id % 2 == 1)
            }
            clock += 0.15
            fake.queue.append(.user(vk: vk, flags: shift ? .maskShift : [], sel: nil))
            while !fake.queue.isEmpty {
                let ev = fake.queue.removeFirst()
                lastWasReturn = false
                switch ev {
                case let .user(vk, flags, _):
                    if engine.handle(vk: vk, flags: flags) == .pass {
                        if vk == 36 { fake.buf.append("\n"); lastWasReturn = true }
                        else if let k = keys.id(vk: vk, shift: flags.contains(.maskShift)) { fake.buf.append(contentsOf: keys.render[fake.actual][k]) }
                    }
                case .back: engine.ourEventSeen(); if !fake.buf.isEmpty { fake.buf.removeLast() }
                case let .text(t): engine.ourEventSeen(); fake.buf.append(contentsOf: t)
                case .repost: engine.ourEventSeen(); fake.buf.append("\n"); lastWasReturn = true
                }
            }
        }
        return (String(fake.buf), fake.actual, lastWasReturn)
    }
    // (typed on US keys, starting layout, expected text, expected layout afterwards)
    let cases: [(String, Int, String, Int)] = [
        ("[d[d :D ", BG, "цаца :D ", BG),             // "МА" -> ":D", stay on Bulgarian
        ("[d[d :DDD ", BG, "цаца :DDD ", BG),
        ("odkf :) ", BG, "дано :) ", BG),
        ("of/,e ;) ", BG, "добре ;) ", BG),
        ("[d[d :D\n", BG, "цаца :D\n", BG),          // before Return: fixed, then Return
        ("lol :D ", EN, "lol :D ", EN),               // already right: untouched
        ("lol :D\n", EN, "lol :D\n", EN),
        ("jd;d ;d ", BG, "тама ма ", BG),             // plain "ма" is a word, not ":d"
    ]
    var out: [String] = []
    for (us, L, want, wantL) in cases {
        let got = run(us, layout: L)
        let ok = got.text == want && got.layout == wantL && (!want.hasSuffix("\n") || got.returnLast)
        out.append("\(ok ? "OK  " : "FAIL") «\(want.replacingOccurrences(of: "\n", with: "⏎"))»"
                   + (ok ? "" : " got «\(got.text.replacingOccurrences(of: "\n", with: "⏎"))» layout=\(got.layout) returnLast=\(got.returnLast)"))
    }
    return "emoticons:\n   " + out.joined(separator: "\n   ")
}

/// The model's memory of earlier text must not leak past Return or a long pause: a Bulgarian
/// sentence followed by "Мисля, че Джоан gg " (both typed right) used to end in "жж".
func memoryTest(model: ModelFiles, cfg: Config) -> String {
    let keys = Keys(model)
    let before = "Изтичането на отпадъчни води от колектора към дерето е преустановено"
    enum Step {
        case text(String, Int), press(UInt16, CGEventFlags), wait(TimeInterval), select(Int)
        case spaceThen(UInt16, CGEventFlags)   // a space, and a key that gets in before our corrections
    }

    func run(_ steps: [Step], start: Int = BG, cfg: Config = cfg, gap: TimeInterval = 0.07) -> (text: String, p: Float) {
        let fake = FakeOS(keys: keys)
        let engine = Engine(det: Detector(model, cfg: cfg), sink: fake)
        var clock = Date(timeIntervalSince1970: 0)
        engine.now = { clock }
        fake.actual = start
        func send(_ vk: UInt16, _ flags: CGEventFlags, then next: FakeOS.Ev? = nil) {
            clock += gap
            fake.queue.append(.user(vk: vk, flags: flags, sel: nil))
            var next = next
            while !fake.queue.isEmpty {
                defer { if let e = next { fake.queue.insert(e, at: 0); next = nil } }
                switch fake.queue.removeFirst() {
                case let .user(vk, flags, _):
                    guard engine.handle(vk: vk, flags: flags) == .pass else { break }
                    if vk == 36 || vk == 76 { fake.buf.append("\n") }
                    else if let k = keys.id(vk: vk, shift: flags.contains(.maskShift)) { fake.buf.append(contentsOf: keys.render[fake.actual][k]) }
                case .back: engine.ourEventSeen(); if !fake.buf.isEmpty { fake.buf.removeLast() }
                case let .text(t): engine.ourEventSeen(); fake.buf.append(contentsOf: t)
                case .repost: engine.ourEventSeen(); fake.buf.append("\n")
                }
            }
        }
        for step in steps {
            switch step {
            case let .text(s, L):   // the keys that give `s` on layout L; the active layout is up to the caller
                for ch in s {
                    let id = (0...keys.spaceId).first { keys.render[L][$0] == String(ch) }!
                    send(id == keys.spaceId ? 49 : Keys.codesByKey[id / 2], id != keys.spaceId && id % 2 == 1 ? .maskShift : [])
                }
            case let .press(vk, flags): send(vk, flags)
            case let .wait(s): clock += s
            case let .select(L): fake.actual = L
            case let .spaceThen(vk, flags): send(49, [], then: .user(vk: vk, flags: flags, sel: nil))
            }
        }
        return (String(fake.buf), engine.det.lastP)
    }

    var out: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") { out.append("\(ok ? "OK  " : "FAIL") \(name)" + (ok ? "" : " got «\(got)»")) }

    // P(Bulgarian) after a line typed with some history must equal the same line typed fresh
    let line = Step.text("Мисля, че Джоан ", BG)
    let fresh = run([line]).p
    let kept = run([.text(before + " ", BG), line]).p
    check("without a break the earlier text still counts", kept != fresh)
    for (name, steps) in [
        ("Return", [Step.press(36, [])]), ("keypad Enter", [.press(76, [])]), ("⇧Return", [.press(36, .maskShift)]),
        ("⌘Return", [.press(36, .maskCommand)]), ("31 s pause", [.text(" ", BG), .wait(31)]),
        ("31 s pause before the space", [.wait(31), .text(" ", BG)]), ("31 s pause before ⌃Space", [.wait(31), .press(49, .maskControl)]),
        ("end of sentence .", [.text(". ", BG)]), ("end of sentence ?\")", [.text("?\") ", BG)]),
    ] {
        check("\(name) clears the memory", run([.text(before, BG)] + steps + [line]).p == fresh)
    }
    check("a 5 s pause keeps the memory", run([.text(before + " ", BG), .wait(5), line]).p == kept)
    check("a pause mid-word keeps the word's context",
          run([.text(before + " Мис", BG), .wait(31), .text("ля,", BG)]).p == run([.text(before + " Мисля,", BG)]).p)
    // the bug itself: "gg" typed right, on the US layout (with the thresholds from back then)
    // after text that leans the model hard enough; the odd ".:" keeps it from ending a sentence
    let old = Config(te: 0.8, teShort: 0.8, tm: 0.995, nmin: 4)
    let long = Step.text("Тя харчи повечето си пари за дрехи: Целта на включването на държавните горски стопанства е да се спре спекулата.:", BG)
    let gg: [Step] = [line, .select(EN), .text("gg ", EN)]
    let leaked = run([long, .text(" ", BG)] + gg, cfg: old).text, cleared = run([long, .press(36, [])] + gg, cfg: old).text
    check("without a break the old bug is still reproduced (gg -> жж)", leaked.hasSuffix("жж "), leaked)
    check("after Return gg stays gg", cleared.hasSuffix("gg "), cleared)
    let strict = run([long, .text(" ", BG)] + gg).text
    check("with today's thresholds gg stays gg even without a break", strict.hasSuffix("gg "), strict)
    // Return pressed while our corrections are still in flight must not overtake them (a
    // 4-letter word is fixed at the space, so the Return can slip in right after it)
    for (name, flags) in [("Return", CGEventFlags()), ("⌘Return", .maskCommand)] {
        let r = run([.text("също", BG), .spaceThen(36, flags)], start: EN).text
        check("fix, \(name), in order", r == "също \n", r.replacingOccurrences(of: "\n", with: "⏎"))
    }
    // a layout change noticed only after the first key: keys on a detector that is told late
    func late(_ us: String, _ tell: (Detector) -> Void) -> [(ins: String, orig: String)] {
        let det = Detector(model, cfg: cfg)
        var fixes: [(String, String)] = [], active = BG
        for (i, ch) in us.enumerated() {
            let id = ch == " " ? keys.spaceId : (0..<keys.spaceId).first { keys.render[EN][$0] == String(ch) }!
            if case let .fix(_, ins, orig, L, _) = det.key(id, active: active) { fixes.append((ins, orig)); active = L }
            if i == 0 { tell(det); active = EN }
        }
        return fixes
    }
    let undo = late("icyf ") { $0.relabelFirstKey(EN) }
    check("missed layout change: fixed, and undo restores what was typed", undo.map(\.ins) == ["също "] && undo.map(\.orig) == ["icyf "], "\(undo)")
    let smile = late(":D ") { $0.relabelFirstKey(EN) }
    check("missed layout change: a correct :D stays", smile.isEmpty, "\(smile)")
    let half = late("cyf icyf ") { $0.skipWord() }
    check("first key not seen: that word is left alone, the next one is fixed", half.map(\.ins) == ["също "], "\(half)")
    // the circuit breaker opening mid-burst may stop correcting, but never eats keys
    let burst = run((0..<14).flatMap { _ in [Step.select(EN), .text("също ", BG)] }, start: EN, gap: 0.002).text
    check("breaker never drops keys", burst.count == 14 * 5, burst)
    return "memory:\n   " + out.joined(separator: "\n   ")
}
