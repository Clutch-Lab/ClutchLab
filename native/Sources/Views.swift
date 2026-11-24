import Foundation

// MARK: - Live window state (filled in by the Live module: restored windows, questions, Claude's status word)

final class LiveState {
    static let shared = LiveState()
    private let lock = NSLock()
    private var _homes: [String: String] = [:]          // sessionId -> tty of a reopened window that held it
    private var _attention: [String: JSON] = [:]        // sessionId -> what it's waiting on
    private var _activity: [String: JSON] = [:]         // sessionId -> {verb, elapsed, at}
    var homes: [String: String] { get { lock.lock(); defer { lock.unlock() }; return _homes } set { lock.lock(); _homes = newValue; lock.unlock() } }
    var attention: [String: JSON] { get { lock.lock(); defer { lock.unlock() }; return _attention } set { lock.lock(); _attention = newValue; lock.unlock() } }
    var activity: [String: JSON] { get { lock.lock(); defer { lock.unlock() }; return _activity } set { lock.lock(); _activity = newValue; lock.unlock() } }
    private var _windows: [[String]] = []                // each Terminal window's tabs (ttys), in order
    var windows: [[String]] { get { lock.lock(); defer { lock.unlock() }; return _windows } set { lock.lock(); _windows = newValue; lock.unlock() } }
    private var _minimized: Set<String> = []             // ttys whose window is minimized
    var minimized: Set<String> { get { lock.lock(); defer { lock.unlock() }; return _minimized } set { lock.lock(); _minimized = newValue; lock.unlock() } }
}

// MARK: - Catch me up summaries (stored in ~/.clutch/summaries.json, shared with the Python version)

final class Summaries {
    static let shared = Summaries()
    private let lock = NSLock()
    private var data: JSON = [:]
    func load() { lock.lock(); data = (readJSON(Paths.summaries) as? JSON) ?? [:]; lock.unlock() }
    func entry(_ sid: String) -> JSON? { lock.lock(); defer { lock.unlock() }; return data[sid] as? JSON }
    func set(_ sid: String, _ e: JSON) { lock.lock(); data[sid] = e; let d = data; lock.unlock(); writeJSON(d, to: Paths.summaries) }

    func view(_ sid: String) -> (Any, String) {
        guard let e = entry(sid), e["about"] != nil else {
            if let e = entry(sid), e["error"] != nil { return (NSNull(), "error") }
            return (NSNull(), "pending")
        }
        var out: JSON = [:]
        for k in ["about", "left_off", "next", "at"] { out[k] = e[k] ?? NSNull() }
        return (out, "ready")
    }

    func needs(_ s: Session) -> Bool {
        let now = Date().timeIntervalSince1970
        let e = entry(s.id)
        if let at = e?["errorAt"] as? Double, now - at < 600 { return false }
        guard let e, e["about"] != nil else { return true }
        let grew = s.messages.count - (e["n"] as? Int ?? 0) >= 2
        return grew && now - s.mtime > 90
    }
}

// MARK: - Local previews (localhost addresses) and artifacts

enum Previews {
    private static let lock = NSLock()
    private static var listenAt = 0.0, listenData: [Int: [String: String]] = [:]
    private static var ownerKey = "", ownerMap: [Int: (cwd: String, n: Int, total: Int)] = [:]
    private static var webish: [String: (Bool, Double)] = [:]
    private static var titles: [String: (Double, String)] = [:]
    static let webMarkers: Set<String> = ["package.json", "index.html", "vite.config.js", "vite.config.ts", "next.config.js", "next.config.mjs",
                                          "manage.py", "astro.config.mjs", "svelte.config.js", "nuxt.config.ts", "Gemfile"]

    /// Local servers running right now: port -> cwd + command. Skips Claude Code's own internal ports.
    static func listening() -> [Int: [String: String]] {
        lock.lock(); defer { lock.unlock() }
        if Date().timeIntervalSince1970 - listenAt < Pace.every(15, 60) { return listenData }
        var byPid: [String: (cmd: String, ports: Set<Int>)] = [:]
        var pid: String?, cmd = ""
        let portRe = re(":(\\d+)$")
        for ln in run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"], timeout: 5).out.split(separator: "\n").map(String.init) {
            guard let f = ln.first else { continue }
            let rest = String(ln.dropFirst())
            if f == "p" { pid = rest } else if f == "c" { cmd = rest }
            else if f == "n", let p = pid, let m = rest.matches(portRe).first, let port = rest.group(m, 1).flatMap(Int.init) {
                var e = byPid[p] ?? (cmd, []); e.ports.insert(port); byPid[p] = e
            }
        }
        let claudePids = Set(Running.shared.sessions().values.map { "\($0["pid"] ?? "")" })
        let version = re("^\\d+\\.\\d+\\.\\d+$")
        let pids = byPid.keys.filter { !claudePids.contains($0) && byPid[$0]!.cmd.matches(version).isEmpty }
        var out: [Int: [String: String]] = [:]
        if !pids.isEmpty {
            var cur: String?
            for ln in run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-Fn", "-p", pids.joined(separator: ",")], timeout: 5).out.split(separator: "\n").map(String.init) {
                guard let f = ln.first else { continue }
                if f == "p" { cur = String(ln.dropFirst()) }
                else if f == "n", let c = cur, let e = byPid[c] { for port in e.ports { out[port] = ["cwd": String(ln.dropFirst()), "cmd": e.cmd] } }
            }
        }
        listenData = out; listenAt = Date().timeIntervalSince1970
        return out
    }

    /// port -> the project that mentions it most (so a passing mention doesn't claim another project's address).
    static func owners() -> [Int: (cwd: String, n: Int, total: Int)] {
        let all = Index.shared.all
        let key = all.map { "\($0.id):\($0.mtime)" }.sorted().joined(separator: ",")
        lock.lock(); defer { lock.unlock() }
        if key == ownerKey { return ownerMap }
        var tally: [Int: [String: Int]] = [:]
        for s in all { for (p, n) in (s.meta["portCounts"] as? [String: Int]) ?? [:] { if let port = Int(p) { tally[port, default: [:]][s.cwd, default: 0] += n } } }
        ownerMap = tally.mapValues { t in let top = t.max { $0.value < $1.value }!; return (top.key, top.value, t.values.reduce(0, +)) }
        ownerKey = key
        return ownerMap
    }

    static func urls(cwd: String, mentioned: [Int], paths: [String: String]) -> [JSON] {
        let live = listening(), own = owners(), home = Paths.home.path
        func belongsElsewhere(_ p: Int) -> Bool {
            guard let o = own[p], o.cwd != cwd else { return false }
            return o.n >= 5 * max(1, o.total - o.n)
        }
        let inside: (String) -> Bool = (cwd == home || cwd == "/") ? { $0 == cwd } : { $0 == cwd || $0.hasPrefix(cwd.hasSuffix("/") ? cwd : cwd + "/") }
        var out: [JSON] = [], seen = Set<Int>()
        let runningHere = live.filter { inside($0.value["cwd"] ?? "") && $0.value["cwd"] != home }.keys.sorted()
        for port in mentioned + runningHere where !seen.contains(port) {
            let l = live[port]
            if !(l.map { inside($0["cwd"] ?? "") } ?? false) && belongsElsewhere(port) { continue }
            seen.insert(port)
            let state = (l.map { inside($0["cwd"] ?? "") } ?? false) ? "running" : (l != nil ? "other" : "off")
            out.append(["url": "http://localhost:\(port)\(paths[String(port)] ?? "")", "port": port, "state": state, "by": state == "other" ? (l?["cmd"] ?? "") : ""])
        }
        let order = ["running": 0, "off": 1, "other": 2]
        return Array(out.enumerated().sorted { (order[$0.element["state"] as! String]!, $0.offset) < (order[$1.element["state"] as! String]!, $1.offset) }.map { $0.element }.prefix(4))
    }

    static func webProject(_ cwd: String) -> Bool {
        if !Gate.folders { return false }
        lock.lock(); defer { lock.unlock() }
        let now = Date().timeIntervalSince1970
        if let hit = webish[cwd], now - hit.1 < 300 { return hit.0 }
        let names = Set((try? FileManager.default.contentsOfDirectory(atPath: cwd)) ?? [])
        let ok = !names.isDisjoint(with: webMarkers)
        webish[cwd] = (ok, now)
        return ok
    }

    static func artifactTitle(_ path: String) -> String {
        var title = ""
        if Gate.folders, let attrs = try? FileManager.default.attributesOfItem(atPath: path), let m = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 {
            lock.lock(); let hit = titles[path]; lock.unlock()
            if let hit, hit.0 == m { title = hit.1 } else {
                if let fh = FileHandle(forReadingAtPath: path) {
                    let head = String(decoding: fh.readData(ofLength: 8192), as: UTF8.self); try? fh.close()
                    if let mm = re("<title[^>]*>([^<]{1,120})</title>", .caseInsensitive).firstMatch(in: head, range: NSRange(head.startIndex..., in: head)), let t = head.group(mm, 1) {
                        title = t.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
                    }
                }
                lock.lock(); titles[path] = (m, title); lock.unlock()
            }
        }
        if !title.isEmpty { return title }
        var stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        if ["index", "page", "main", "app"].contains(stem.lowercased()) { let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent; if !parent.isEmpty { stem = parent } }
        let t = stem.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return t.prefix(1).uppercased() + t.dropFirst().lowercased()
    }

    static func artifacts(_ arts: [JSON]?) -> [JSON] {
        (arts ?? []).compactMap { a in
            guard let url = a["url"] as? String, url.hasPrefix("https://claude.ai/") else { return nil }
            var title = artifactTitle(a["file"] as? String ?? "")
            let desc = a["desc"] as? String ?? ""
            if !title.lowercased().matches(re("^[0-9a-f]{6,}( [0-9a-f]{3,})*$")).isEmpty {
                let words = desc.split(separator: " ")
                title = desc.isEmpty ? "Untitled artifact" : words.prefix(6).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ",.:;")) + (words.count > 6 ? "…" : "")
            }
            return ["url": url, "title": title, "desc": desc, "versions": a["versions"] ?? 1]
        }
    }
}

// MARK: - What the page sees for each session

enum Views {
    static func session(_ s: Session) -> JSON {
        let m = s.meta, id = s.id, cwd = s.cwd
        let st = (Store.shared.get(id) as? JSON) ?? [:]
        let auto = nonEmpty(m["customTitle"] as? String) ?? nonEmpty(m["aiTitle"] as? String) ?? (nonEmpty(m["firstPrompt"] as? String) ?? "Untitled session").prefixChars(70)
        let run = Running.shared.sessions()[id]
        let live = LiveState.shared
        var activity: Any = NSNull()
        if let a = live.activity[id], run != nil, let at = a["at"] as? Double, Date().timeIntervalSince1970 - at < 15 {
            activity = ["verb": a["verb"] ?? "", "elapsed": a["elapsed"] ?? ""]
        }
        let (summary, summaryState) = Summaries.shared.view(id)
        var v: JSON = [
            "running": run != nil,
            "working": (run?["status"] as? String) == "busy",
            "runningIn": run?["where"] ?? NSNull(),
            "handle": run?["name"] ?? NSNull(),
            "liveSince": run?["since"] ?? NSNull(),
            "canFocus": run != nil && !(run?["tty"] is NSNull) && (run?["where"] as? String) == "terminal",
            "hasHome": run == nil && live.homes[id] != nil,
            "attention": live.attention[id] ?? NSNull(),
            "project": Names.project(cwd), "folder": Names.folder(cwd),
            "autoTitle": auto, "title": nonEmpty(st["name"] as? String) ?? auto,
            "firstPrompt": m["firstPrompt"] ?? NSNull(),
            "favorite": (st["favorite"] as? Bool) ?? false,
            "color": st["color"] ?? NSNull(), "note": st["note"] ?? "",
            "cwdExists": folderExists(cwd),
            "urls": Previews.urls(cwd: cwd, mentioned: (m["ports"] as? [Int]) ?? [], paths: (m["portPaths"] as? [String: String]) ?? [:]),
            "webProject": Previews.webProject(cwd),
            "artifacts": Previews.artifacts(m["artifacts"] as? [JSON]),
            "activity": activity, "summary": summary, "summaryState": summaryState,
        ]
        for k in ["id", "cwd", "branch", "source", "started", "updated", "userTurns", "cost"] { v[k] = m[k] ?? NSNull() }
        // "Tab 2 of 2": this session shares its Terminal window with another tab.
        let tty: String? = run != nil ? ((run?["where"] as? String) == "terminal" ? run?["tty"] as? String : nil) : live.homes[id]
        v["minimized"] = tty.map { live.minimized.contains($0) } ?? false
        if let tty, let win = live.windows.first(where: { $0.contains(tty) }), win.count > 1, let i = win.firstIndex(of: tty) {
            v["tab"] = i + 1; v["tabs"] = win.count
            var byTty: [String: String] = [:]
            for (sid, r) in Running.shared.sessions() { if let t = r["tty"] as? String { byTty[t] = sid } }
            for (sid, t) in live.homes where byTty[t] == nil { byTty[t] = sid }
            let mates = win.filter { $0 != tty }.compactMap { byTty[$0] }.compactMap { Index.shared[$0] }.map { other -> String in
                let ost = (Store.shared.get(other.id) as? JSON) ?? [:]
                return nonEmpty(ost["name"] as? String) ?? nonEmpty(other.meta["customTitle"] as? String) ?? nonEmpty(other.meta["aiTitle"] as? String) ?? "another session"
            }
            v["tabMates"] = mates
        }
        return v
    }

    static func resumeCommand(_ v: JSON) -> String {
        let keep = (Store.shared.settings["keepFullHistory"] as? Bool) ?? true
        return "cd \(shellQuote(v["cwd"] as? String ?? "")) && \(keep ? "DISABLE_AUTO_COMPACT=1 " : "")claude --resume \(v["id"] as? String ?? "")"
    }
}

/// Same rules as Python's shlex.quote.
func shellQuote(_ s: String) -> String {
    if s.isEmpty { return "''" }
    if s.range(of: "[^\\w@%+=:,./-]", options: .regularExpression) == nil { return s }
    return "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
}
