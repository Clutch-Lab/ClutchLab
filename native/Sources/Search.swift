import Foundation
import SQLite3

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
        let lower = text.lowercased()
        guard let r = wordRange(lower, term) else { return nil }
        let i = lower.distance(from: lower.startIndex, to: r.lowerBound)
        let start = max(0, i - width), end = min(text.count, i + term.count + width)
        let a = text.index(text.startIndex, offsetBy: start), b = text.index(text.startIndex, offsetBy: end)
        return (start > 0 ? "…" : "") + text[a..<b].replacingOccurrences(of: "\n", with: " ") + (end < text.count ? "…" : "")
    }

    /// Words match from their start: "ford" finds "Ford", "Ford's", "fords", never "afford"; "fusion" never "confusion".
    static func isWordStart(_ s: String, _ i: String.Index) -> Bool {
        guard i > s.startIndex else { return true }
        let c = s[s.index(before: i)]
        return !(c.isLetter || c.isNumber)
    }
    static func wordRange(_ hay: String, _ needle: String, from: String.Index? = nil) -> Range<String.Index>? {
        var lo = from ?? hay.startIndex
        while lo < hay.endIndex, let r = hay.range(of: needle, range: lo..<hay.endIndex) {
            if isWordStart(hay, r.lowerBound) { return r }
            lo = hay.index(after: r.lowerBound)
        }
        return nil
    }
    static func count(_ hay: String, _ needle: String) -> Int {
        var n = 0, lo = hay.startIndex
        while let r = wordRange(hay, needle, from: lo) { n += 1; lo = r.upperBound }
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

    static var useFullText = true   // false only to compare against the older word-scan search

    static func head(_ v: JSON) -> String {
        let summ = v["summary"] as? JSON ?? [:]
        return ([v["title"], v["autoTitle"], v["project"], v["folder"], v["note"]].map { "\($0 ?? "")" } + [["about", "left_off", "next"].map { summ[$0] as? String ?? "" }.joined(separator: " ")]).joined(separator: " ").lowercased()
    }

    /// Build or catch up the on-disk index in the background (at launch), so the first search is instant.
    static func warmIndex() {
        guard FullText.shared.ok else { return }
        FullText.shared.sync(Index.shared.all.map { s in (s.id, s.mtime, head(Views.session(s)), s.blob) })
    }

    private static func run(_ rest: String, _ rng: (Date, Date)?) -> ([JSON], JSON) {
        let raw = rest.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_'-")).inverted).filter { !$0.isEmpty }
        let nonStop = raw.filter { !stopwords.contains($0) }
        let terms = nonStop.isEmpty ? raw : nonStop
        let ignored = raw.filter { !terms.contains($0) }
        if !terms.isEmpty, useFullText, FullText.shared.ok { return runFullText(terms, ignored, rng) }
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
                    let inHead = wordRange(head, variant) != nil, nBody = count(s.blob, variant)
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
            // The words side by side, as typed ("ford fusion"), count for much more than the same words scattered around.
            if terms.count >= 2 {
                let phrase = terms.joined(separator: " ")
                if wordRange(head, phrase) != nil { score += 60 }
                let np = count(s.blob, phrase)
                if np > 0 { score += 30 + min(np, 10) * 3; if firstHit != nil { firstHit = phrase } }
            }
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

    // MARK: full-text search (SQLite FTS5, built into macOS)
    // Ranking is BM25, the standard relevance formula: rarer words count more, a word in the title or notes counts
    // far more than one deep in a long conversation, and long sessions don't win just by being long.
    // On top of it, only what SQLite doesn't do: typo fixes, date phrases, and "most of your words" for long queries.
    private static func runFullText(_ terms: [String], _ ignored: [String], _ rng: (Date, Date)?) -> ([JSON], JSON) {
        let ft = FullText.shared
        let all = Index.shared.all
        var views: [String: JSON] = [:]
        var rows: [(String, Double, String, String)] = []
        for s in all {
            let v = Views.session(s); views[s.id] = v
            rows.append((s.id, s.mtime, head(v), s.blob))
        }
        ft.sync(rows)
        let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

        // Each word: sessions that have it (from the word's start). A word found nowhere tries its closest real word.
        var perTerm: [String: [String: Double]] = [:], used: [String: String] = [:], corrections: JSON = [:]
        for t in terms {
            var hits = ft.match(FullText.expr(t))
            used[t] = t
            if hits.isEmpty, t.count >= 4, Int(t) == nil, let w = closeMatch(t, ft.vocabulary()), w != t {
                let alt = ft.match(FullText.expr(w))
                if !alt.isEmpty { hits = alt; used[t] = w; corrections[t] = w }
            }
            perTerm[t] = hits
        }
        let need = terms.count <= 2 ? terms.count : Int((Double(terms.count) / 2).rounded(.up))
        let words = terms.map { used[$0]! }
        let rank = ft.match(words.map { FullText.expr($0) }.joined(separator: " OR "))          // one BM25 score over all your words
        // The exact word counts double: "car" means car before it means carrier or cargo.
        let exact = ft.match(words.map { FullText.expr($0, prefix: false) }.joined(separator: " OR "))
        let phrase: [String: Double] = words.count >= 2 ? ft.match(FullText.expr(words.joined(separator: " "))) : [:]   // side by side, as typed

        var results: [(JSON, Int, Bool, Double)] = []
        for (sid, bm) in rank {
            guard var v = views[sid], let s = byId[sid], inRange(v, rng) else { continue }
            let matched = terms.filter { perTerm[$0]?[sid] != nil }.count
            if matched < need { continue }
            let together = phrase[sid] != nil
            let first = together ? words.joined(separator: " ") : terms.first { perTerm[$0]?[sid] != nil }.map { used[$0]! }
            var hits: [JSON] = []
            if let fh = first {
                for msg in s.messages {
                    if let sn = snippet(msg["text"] as? String ?? "", fh) { hits.append(["role": msg["role"] ?? "", "text": sn]); if hits.count >= 3 { break } }
                }
            }
            let fav = (v["favorite"] as? Bool) == true
            let score = -(bm + 2 * (exact[sid] ?? 0)) * (fav ? 1.05 : 1)
            v["score"] = Int(score * 100); v["matched"] = matched; v["hits"] = hits
            results.append((v, matched, together, score))
        }
        results.sort { a, b in
            if a.1 != b.1 { return a.1 > b.1 }                 // more of your words first
            if a.2 != b.2 { return a.2 }                         // then your words side by side
            if abs(a.3 - b.3) > 1e-9 { return a.3 > b.3 }        // then relevance
            return (a.0["updated"] as? String ?? "") > (b.0["updated"] as? String ?? "")
        }
        return (results.map(\.0), ["corrections": corrections, "ignored": ignored, "terms": terms, "engine": "fts5"])
    }
}

/// The on-disk word index: ~/.clutch/search.sqlite, readable by you only, rebuilt from your sessions any time.
/// Only changed sessions are re-indexed, and only when you search (or once at launch), so it costs nothing while idle.
final class FullText {
    static let shared = FullText()
    static let version = "1"
    private var db: OpaquePointer?
    private let lock = NSLock()
    private var known: [String: (rid: Int64, mtime: Double, head: String)] = [:]
    private var vocab: [String]?
    private(set) var ok = false

    /// A word as SQLite expects it: its pieces as a phrase, the last one matching from its start ("ford's" → "ford s"*).
    static func expr(_ text: String, prefix: Bool = true) -> String {
        let parts = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return parts.isEmpty ? "\"\"" : "\"" + parts.joined(separator: " ") + (prefix ? "\"*" : "\"")
    }

    private init() {
        Paths.prepare()
        let url = Paths.data.appendingPathComponent("search.sqlite")
        if !open(url) {
            // Damaged or from an older layout: it's only an index, so start over.
            sqlite3_close(db); db = nil
            for ext in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + ext) }
            ok = open(url)
        } else { ok = true }
    }

    private func open(_ url: URL) -> Bool {
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { return false }
        chmod(url.path, 0o600)
        guard exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; CREATE TABLE IF NOT EXISTS info(k TEXT PRIMARY KEY, v TEXT)") else { return false }
        if scalar("SELECT v FROM info WHERE k='version'") != FullText.version {
            guard exec("DROP TABLE IF EXISTS vocab; DROP TABLE IF EXISTS docs; DROP TABLE IF EXISTS docmeta") else { return false }
        }
        guard exec("""
            CREATE VIRTUAL TABLE IF NOT EXISTS docs USING fts5(sid UNINDEXED, head, body, tokenize='unicode61 remove_diacritics 2');
            CREATE TABLE IF NOT EXISTS docmeta(sid TEXT PRIMARY KEY, rid INTEGER, mtime REAL, head TEXT);
            CREATE VIRTUAL TABLE IF NOT EXISTS vocab USING fts5vocab(docs, 'row');
            INSERT OR REPLACE INTO info VALUES('version', '\(FullText.version)');
            """) else { return false }
        // Prove it works before trusting it.
        guard scalar("SELECT count(*) FROM docs WHERE docs MATCH '\"clutchcheck\"*'") != nil else { return false }
        known = [:]
        query("SELECT sid, rid, mtime, head FROM docmeta") { st in
            known[col(st, 0)] = (sqlite3_column_int64(st, 1), sqlite3_column_double(st, 2), col(st, 3))
        }
        return true
    }

    /// Bring the index up to date: add new sessions, re-index changed ones, drop deleted ones.
    func sync(_ sessions: [(id: String, mtime: Double, head: String, blob: String)]) {
        lock.lock(); defer { lock.unlock() }
        guard ok else { return }
        var changed = false
        let present = Set(sessions.map(\.id))
        let stale = sessions.filter { s in known[s.id].map { $0.mtime != s.mtime || $0.head != s.head } ?? true }
        let gone = known.keys.filter { !present.contains($0) }
        if stale.isEmpty && gone.isEmpty { return }
        _ = exec("BEGIN")
        for sid in gone { if let k = known[sid] { delete(k.rid, sid) }; known[sid] = nil; changed = true }
        for s in stale {
            if let k = known[s.id] { delete(k.rid, s.id) }
            var st: OpaquePointer?
            if sqlite3_prepare_v2(db, "INSERT INTO docs(sid, head, body) VALUES(?,?,?)", -1, &st, nil) == SQLITE_OK {
                bind(st, 1, s.id); bind(st, 2, s.head); bind(st, 3, s.blob)
                if sqlite3_step(st) == SQLITE_DONE {
                    let rid = sqlite3_last_insert_rowid(db)
                    var m: OpaquePointer?
                    if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO docmeta VALUES(?,?,?,?)", -1, &m, nil) == SQLITE_OK {
                        bind(m, 1, s.id); sqlite3_bind_int64(m, 2, rid); sqlite3_bind_double(m, 3, s.mtime); bind(m, 4, s.head)
                        sqlite3_step(m)
                    }
                    sqlite3_finalize(m)
                    known[s.id] = (rid, s.mtime, s.head); changed = true
                }
            }
            sqlite3_finalize(st)
        }
        _ = exec("COMMIT")
        if changed { vocab = nil }
    }

    private func delete(_ rid: Int64, _ sid: String) {
        var st: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM docs WHERE rowid=?", -1, &st, nil) == SQLITE_OK { sqlite3_bind_int64(st, 1, rid); sqlite3_step(st) }
        sqlite3_finalize(st)
        if sqlite3_prepare_v2(db, "DELETE FROM docmeta WHERE sid=?", -1, &st, nil) == SQLITE_OK { bind(st, 1, sid); sqlite3_step(st) }
        sqlite3_finalize(st)
    }

    /// Session id → BM25 score (more negative = more relevant). Title and notes weigh 8× the conversation.
    func match(_ expression: String) -> [String: Double] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: Double] = [:]
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT sid, bm25(docs, 0.0, 8.0, 1.0) FROM docs WHERE docs MATCH ?", -1, &st, nil) == SQLITE_OK else { return out }
        bind(st, 1, expression)
        while sqlite3_step(st) == SQLITE_ROW { out[col(st, 0)] = sqlite3_column_double(st, 1) }
        sqlite3_finalize(st)
        return out
    }

    /// Every distinct word in your sessions, for "did you mean". Cached until something changes.
    func vocabulary() -> [String] {
        lock.lock(); defer { lock.unlock() }
        if let v = vocab { return v }
        var w: [String] = []
        query("SELECT term FROM vocab WHERE length(term) BETWEEN 3 AND 30") { st in w.append(col(st, 0)) }
        vocab = w
        return w
    }

    // MARK: small SQLite helpers
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private func bind(_ st: OpaquePointer?, _ i: Int32, _ s: String) { sqlite3_bind_text(st, i, s, -1, FullText.transient) }
    private func col(_ st: OpaquePointer?, _ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
    private func exec(_ sql: String) -> Bool { sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK }
    private func scalar(_ sql: String) -> String? {
        var st: OpaquePointer?, out: String?
        if sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, sqlite3_step(st) == SQLITE_ROW { out = col(st, 0) }
        sqlite3_finalize(st)
        return out
    }
    private func query(_ sql: String, _ row: (OpaquePointer?) -> Void) {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
        while sqlite3_step(st) == SQLITE_ROW { row(st) }
        sqlite3_finalize(st)
    }
}
