import Foundation

/// Search built for how people remember: "that speaker thing from last week", with typos.
/// Time phrases become a date filter, filler words are dropped, misspellings match the closest real word,
/// and results rank by how many of your words they contain. Mirrors the Python version.
enum Search {
    static let stopwords: Set<String> = Set("""
    a an and or the of to in on for from with about that this those these thing things stuff
    session sessions chat chats conversation convo one my me i we was were is it its where what when which did do
    does working worked work on at by find look looking up some any there here was had have
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
    static let wordRe = re("[a-z0-9][a-z0-9'-]{2,}")
    static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    private static let lock = NSLock()
    private static var vocabKey = "", vocabSet = Set<String>(), vocabList: [String] = []

    static func words(_ s: String) -> [String] { s.matches(wordRe).compactMap { s.group($0, 0) } }

    static func vocabulary() -> (Set<String>, [String]) {
        let all = Index.shared.all
        let names = (Store.shared.settings["projectNames"] as? JSON) ?? [:]
        let key = all.map { "\($0.id):\($0.mtime)" }.sorted().joined(separator: ",") + "|" + names.keys.sorted().map { "\($0)=\(names[$0] ?? "")" }.joined(separator: ",")
        lock.lock(); defer { lock.unlock() }
        if key == vocabKey { return (vocabSet, vocabList) }
        var w = Set<String>()
        for s in all {
            w.formUnion(words(s.blob))
            let m = s.meta
            let head = [m["aiTitle"] as? String, m["customTitle"] as? String, Names.project(s.cwd), Names.folder(s.cwd)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ").lowercased()
            w.formUnion(words(head))
        }
        vocabKey = key; vocabSet = w; vocabList = w.sorted()
        return (vocabSet, vocabList)
    }

    // MARK: difflib.get_close_matches(word, possibilities, n=1, cutoff=0.8)
    static func ratio(_ a: [Character], _ b: [Character]) -> Double {
        func matches(_ a: ArraySlice<Character>, _ b: ArraySlice<Character>) -> Int {
            // longest common block (Ratcliff/Obershelp), then recurse on both sides
            var best = 0, bi = a.startIndex, bj = b.startIndex
            var prev = [Int](repeating: 0, count: b.count + 1)
            for (ii, ca) in zip(a.indices, a) {
                var cur = [Int](repeating: 0, count: b.count + 1)
                for (jj, cb) in zip(b.indices, b) where ca == cb {
                    let k = prev[jj - b.startIndex] + 1
                    cur[jj - b.startIndex + 1] = k
                    if k > best { best = k; bi = ii - k + 1; bj = jj - k + 1 }
                }
                prev = cur
            }
            if best == 0 { return 0 }
            return best + matches(a[a.startIndex..<bi], b[b.startIndex..<bj]) + matches(a[(bi + best)...], b[(bj + best)...])
        }
        let total = a.count + b.count
        return total == 0 ? 1 : 2.0 * Double(matches(a[...], b[...])) / Double(total)
    }

    static func closeMatch(_ word: String, _ list: [String], cutoff: Double = 0.8) -> String? {
        let w = Array(word)
        var counts: [Character: Int] = [:]
        for c in w { counts[c, default: 0] += 1 }
        var best: (Double, String)?
        for cand in list {
            let c = Array(cand), total = Double(w.count + c.count)
            if 2.0 * Double(min(w.count, c.count)) / total < cutoff { continue }      // real_quick_ratio
            var avail = counts, m = 0
            for ch in c { if let n = avail[ch], n > 0 { avail[ch] = n - 1; m += 1 } }
            if 2.0 * Double(m) / total < cutoff { continue }                              // quick_ratio
            let r = ratio(c, w)  // difflib compares possibility (a) to word (b)
            if r >= cutoff, best == nil || r > best!.0 || (r == best!.0 && cand > best!.1) { best = (r, cand) }
        }
        return best?.1
    }

    // MARK: time phrases
    static func parseTime(_ q: String) -> (String, (Date, Date)?, String?) {
        let cal = Calendar.current, now = Date()
        let today = cal.startOfDay(for: now)
        func add(_ d: Date, days: Int) -> Date { cal.date(byAdding: .day, value: days, to: d)! }
        let soon = now.addingTimeInterval(60)
        let weekday = (cal.component(.weekday, from: today) + 5) % 7  // Monday = 0 like Python
        let weekStart = add(today, days: -weekday)
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: today))!
        let prevMonthStart = cal.date(from: cal.dateComponents([.year, .month], from: add(monthStart, days: -1)))!
        func cut(_ m: NSTextCheckingResult) -> String {
            let r = Range(m.range, in: q)!
            return (String(q[..<r.lowerBound]) + " " + String(q[r.upperBound...])).trimmingCharacters(in: .whitespaces)
        }
        let simple: [(String, (NSTextCheckingResult) -> (Date, Date, String))] = [
            ("\\btoday\\b", { _ in (today, soon, "Today") }),
            ("\\byesterday\\b", { _ in (add(today, days: -1), today, "Yesterday") }),
            ("\\b(this|current) week\\b", { _ in (weekStart, soon, "This week") }),
            ("\\b(last|past|previous) week\\b", { _ in (add(weekStart, days: -7), weekStart, "Last week") }),
            ("\\b(last|past) (7|seven) days\\b", { _ in (add(today, days: -7), soon, "Last 7 days") }),
            ("\\bthis month\\b", { _ in (monthStart, soon, "This month") }),
            ("\\b(last|past|previous) month\\b", { _ in (prevMonthStart, monthStart, "Last month") }),
            ("\\b(\\d{1,2}) days? ago\\b", { m in let n = Int(q.group(m, 1)!)!; return (add(today, days: -n), add(today, days: -n + 1), "\(n) days ago") }),
        ]
        for (pat, fn) in simple {
            if let m = re(pat).firstMatch(in: q, range: NSRange(q.startIndex..., in: q)) { let r = fn(m); return (cut(m), (r.0, r.1), r.2) }
        }
        if let m = re("\\b(?:last |on )?(" + weekdays.joined(separator: "|") + ")\\b").firstMatch(in: q, range: NSRange(q.startIndex..., in: q)) {
            let name = q.group(m, 1)!, wd = weekdays.firstIndex(of: name)!
            var back = ((weekday - wd) % 7 + 7) % 7
            if back == 0 && q.group(m, 0)!.hasPrefix("last") { back = 7 }
            let day = add(today, days: -back)
            return (cut(m), (day, add(day, days: 1)), name.capitalized)
        }
        if let m = re("\\brecent(ly)?\\b").firstMatch(in: q, range: NSRange(q.startIndex..., in: q)) { return (cut(m), (add(today, days: -3), soon), "Recently") }
        if let m = re("\\b(?:in )?(" + months.joined(separator: "|") + "|jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec)\\b").firstMatch(in: q, range: NSRange(q.startIndex..., in: q)) {
            let g = q.group(m, 1)!
            let mi = months.firstIndex(of: g) ?? (g.hasPrefix("sep") ? 8 : months.firstIndex { $0.hasPrefix(String(g.prefix(3))) }!)
            let curMonth = cal.component(.month, from: today) - 1
            let year = cal.component(.year, from: today) - (mi <= curMonth ? 0 : 1)
            let first = cal.date(from: DateComponents(year: year, month: mi + 1, day: 1))!
            let next = cal.date(byAdding: .month, value: 1, to: first)!
            return (cut(m), (first, next), months[mi].capitalized)
        }
        return (q, nil, nil)
    }

    static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    static let isoPlain = ISO8601DateFormatter()
    static func date(_ s: Any?) -> Date? { guard let s = s as? String, !s.isEmpty else { return nil }; return iso.date(from: s) ?? isoPlain.date(from: s) }

    static func inRange(_ v: JSON, _ rng: (Date, Date)?) -> Bool {
        guard let rng else { return true }
        guard let s = date(v["started"]), let u = date(v["updated"]) else { return false }
        return s < rng.1 && u >= rng.0
    }

    static func snippet(_ text: String, _ term: String, width: Int = 90) -> String? {
        guard let r = text.lowercased().range(of: term) else { return nil }
        let lower = text.lowercased()
        let i = lower.distance(from: lower.startIndex, to: r.lowerBound)
        let start = max(0, i - width), end = min(text.count, i + term.count + width)
        let a = text.index(text.startIndex, offsetBy: start), b = text.index(text.startIndex, offsetBy: end)
        return (start > 0 ? "…" : "") + text[a..<b].replacingOccurrences(of: "\n", with: " ") + (end < text.count ? "…" : "")
    }

    static func count(_ hay: String, _ needle: String) -> Int {
        var n = 0, range = hay.startIndex..<hay.endIndex
        while let r = hay.range(of: needle, range: range) { n += 1; range = r.upperBound..<hay.endIndex }
        return n
    }

    static func run(_ query: String) -> ([JSON], JSON) {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        let (rest, rng, label) = parseTime(q)
        var (results, info) = run(rest, rng)
        info["time"] = label ?? NSNull()
        if rng != nil, results.isEmpty, !((info["terms"] as? [String]) ?? []).isEmpty {
            (results, info) = run(rest, nil)
            info["time"] = label ?? NSNull(); info["timeRelaxed"] = true
        }
        return (results, info)
    }

    private static func run(_ rest: String, _ rng: (Date, Date)?) -> ([JSON], JSON) {
        let raw = rest.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_'-")).inverted).filter { !$0.isEmpty }
        let nonStop = raw.filter { !stopwords.contains($0) }
        let terms = nonStop.isEmpty ? raw : nonStop
        let ignored = raw.filter { !terms.contains($0) }
        var variants: [String: [String]] = [:]
        if !terms.isEmpty {
            let (vset, vlist) = vocabulary()
            for t in terms {
                var vs = [t]
                if t.count >= 4, Int(t) == nil, !vset.contains(t), let w = closeMatch(t, vlist), w != t { vs.append(w) }
                variants[t] = vs
            }
        }
        let need = terms.count <= 2 ? terms.count : Int((Double(terms.count) / 2).rounded(.up))
        var exactFound = Dictionary(uniqueKeysWithValues: terms.map { ($0, false) }), fuzzyUsed: [String: String] = [:]
        var results: [JSON] = []
        for s in Index.shared.all {
            var v = Views.session(s)
            if !inRange(v, rng) { continue }
            let summ = v["summary"] as? JSON ?? [:]
            let head = ([v["title"], v["autoTitle"], v["project"], v["folder"], v["note"]].map { "\($0 ?? "")" } + [["about", "left_off", "next"].map { summ[$0] as? String ?? "" }.joined(separator: " ")]).joined(separator: " ").lowercased()
            var score = 0, matched = 0, headMatched = 0
            var firstHit: String?
            for t in terms {
                var best = 0
                for (i, variant) in (variants[t] ?? [t]).enumerated() {
                    var inHead = false, nBody = 0
                    if variant.count <= 3 {  // short words: word starts only ("car" ≠ "scary")
                        let pat = re("\\b" + NSRegularExpression.escapedPattern(for: variant))
                        inHead = !head.matches(pat).isEmpty; nBody = s.blob.matches(pat).count
                    } else { inHead = head.contains(variant); nBody = count(s.blob, variant) }
                    if inHead || nBody > 0 {
                        best = max(best, (inHead ? 50 : 0) + min(nBody, 20) - (i > 0 ? 5 : 0))
                        headMatched += inHead ? 1 : 0
                        if firstHit == nil { firstHit = variant }
                        if i == 0 { exactFound[t] = true } else if fuzzyUsed[t] == nil { fuzzyUsed[t] = variant }
                        break
                    }
                }
                if best > 0 { matched += 1; score += best }
            }
            if !terms.isEmpty && matched < need { continue }
            var hits: [JSON] = []
            if let fh = firstHit {
                for msg in s.messages {
                    if let sn = snippet(msg["text"] as? String ?? "", fh) { hits.append(["role": msg["role"] ?? "", "text": sn]); if hits.count >= 3 { break } }
                }
            }
            if (v["favorite"] as? Bool) == true { score += 5 }
            v["score"] = score; v["matched"] = matched; v["headMatched"] = headMatched; v["hits"] = hits
            results.append(v)
        }
        results.sort { a, b in
            let ka = (a["matched"] as! Int, a["headMatched"] as! Int, a["score"] as! Int), kb = (b["matched"] as! Int, b["headMatched"] as! Int, b["score"] as! Int)
            if ka != kb { return ka > kb }
            return (a["updated"] as? String ?? "") > (b["updated"] as? String ?? "")
        }
        var corrections: JSON = [:]
        for t in terms where exactFound[t] != true { if let f = fuzzyUsed[t] { corrections[t] = f } }
        return (results, ["corrections": corrections, "ignored": ignored, "terms": terms])
    }
}
