import Foundation

// MARK: - Paths & JSON helpers

enum Paths {
    static let home: URL = {
        #if CLUTCH_DEV
        // Screenshot tests only: a pretend home folder with made-up sessions.
        if let h = ProcessInfo.processInfo.environment["CLUTCH_TEST_HOME"] { return URL(fileURLWithPath: h) }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
    }()
    static let projects = home.appendingPathComponent(".claude/projects")
    static let runDir = home.appendingPathComponent(".claude/sessions")
    static let data = home.appendingPathComponent(".clutch")
    static let cache = data.appendingPathComponent("cache")
    static let state = data.appendingPathComponent("state.json")
    static let summaries = data.appendingPathComponent("summaries.json")
    static let closed = data.appendingPathComponent("closed")

    /// Everything Clutch Lab writes holds bits of your conversations: readable by you only.
    static func prepare() {
        umask(0o077)
        for dir in [data, cache] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }
}

typealias JSON = [String: Any]

func readJSON(_ url: URL) -> Any? {
    guard let d = try? Data(contentsOf: url) else { return nil }
    return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
}

/// Atomic write (temp file + rename), private permissions.
func writeJSON(_ obj: Any, to url: URL, pretty: Bool = false) {
    guard let d = try? JSONSerialization.data(withJSONObject: obj, options: pretty ? [.prettyPrinted, .sortedKeys] : []) else { return }
    let tmp = url.deletingPathExtension().appendingPathExtension("tmp")
    do {
        try d.write(to: tmp)
        chmod(tmp.path, 0o600)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
    } catch {
        try? d.write(to: url)
    }
}

extension String {
    func prefixChars(_ n: Int) -> String { count <= n ? self : String(prefix(n)) }
    func matches(_ re: NSRegularExpression) -> [NSTextCheckingResult] { re.matches(in: self, range: NSRange(startIndex..., in: self)) }
    func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
        guard i < m.numberOfRanges, let r = Range(m.range(at: i), in: self) else { return nil }
        return String(self[r])
    }
}

/// Compiled patterns are kept, so hot loops (search, Terminal scans) don't rebuild the same one again and again.
private var reCache: [String: NSRegularExpression] = [:]
private let reLock = NSLock()
func re(_ p: String, _ opts: NSRegularExpression.Options = []) -> NSRegularExpression {
    let key = "\(opts.rawValue)|" + p
    reLock.lock(); defer { reLock.unlock() }
    if let r = reCache[key] { return r }
    let r = try! NSRegularExpression(pattern: p, options: opts)
    if reCache.count > 2000 { reCache.removeAll() }
    reCache[key] = r
    return r
}

/// How often background checks run. Quick while you're looking at Clutch Lab (a window or the menu bar panel
/// is showing), slow otherwise, and twice as slow again in Low Power Mode. The app sets `visible`.
enum Pace {
    static var visible = true
    static var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    static func every(_ shown: Double, _ hidden: Double) -> Double { (visible ? shown : hidden) * (lowPower ? 2 : 1) }
    /// Wait until it's time for the next check. Re-checks each second, so opening the window speeds things up right away.
    static func wait(_ shown: Double, _ hidden: Double) {
        let start = Date().timeIntervalSince1970
        while Date().timeIntervalSince1970 - start < every(shown, hidden) { Thread.sleep(forTimeInterval: 1) }
    }
}
func nonEmpty(_ s: String?) -> String? { (s?.isEmpty ?? true) ? nil : s }

// MARK: - State (favorites, names, settings…) shared with the Python version in ~/.clutch/state.json

final class Store {
    static let shared = Store()
    private let lock = NSLock()
    private(set) var state: JSON = [:]

    func load() { lock.lock(); state = (readJSON(Paths.state) as? JSON) ?? [:]; lock.unlock() }
    func save() { lock.lock(); let s = state; lock.unlock(); writeJSON(s, to: Paths.state, pretty: true) }
    func get(_ key: String) -> Any? { lock.lock(); defer { lock.unlock() }; return state[key] }
    func set(_ key: String, _ value: Any?) { lock.lock(); state[key] = value; lock.unlock() }
    var settings: JSON { (get("_settings") as? JSON) ?? [:] }
    func updateSettings(_ f: (inout JSON) -> Void) { lock.lock(); var s = (state["_settings"] as? JSON) ?? [:]; f(&s); state["_settings"] = s; lock.unlock() }
}

// MARK: - Parsing Claude Code transcripts (read-only)

struct Session {
    var meta: JSON
    var messages: [JSON]
    var blob: String
    var mtime: Double
    var id: String { meta["id"] as? String ?? "" }
    var cwd: String { meta["cwd"] as? String ?? "" }
}

enum Parser {
    static let cacheVersion = 7   // 7: automated sessions (entrypoint sdk-*)
    static let uuid = re("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
    static let noise = ["<local-command", "<command-", "Caveat:", "<system-reminder", "[Request interrupted"]
    static let localURL = re("(?:https?://)?(?:localhost|127\\.0\\.0\\.1|0\\.0\\.0\\.0):(\\d{2,5})(?![\\d])(/[A-Za-z0-9_\\-./]*)?")
    static let published = re("Published (/[^\"\\n]+?) at (https://claude\\.ai/(?:code/)?artifact/[A-Za-z0-9_-]{6,64})")
    static let asset = re("\\.(js|css|png|jpe?g|gif|svg|ico|map|json|txt|woff2?)$", .caseInsensitive)
    static let cmdName = re("<command-name>(.*?)</command-name>")
    static let cmdArgs = re("<command-args>(.*?)</command-args>", .dotMatchesLineSeparators)
    static let notPages: Set<Int> = [5432, 3306, 6379, 27017, 9229, 9222, 11434]

    static func text(_ content: Any?) -> String {
        if let s = content as? String { return s }
        if let arr = content as? [Any] {
            return arr.compactMap { ($0 as? JSON).flatMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil } }
                .filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return ""
    }

    static func cleanUser(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "" }
        if let m = cmdName.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let name = t.group(m, 1) {
            let args = cmdArgs.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)).flatMap { t.group($0, 1) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (name + " " + args).trimmingCharacters(in: .whitespaces)
        }
        if noise.contains(where: { t.hasPrefix($0) }) { return "" }
        return t
    }

    static func pagePath(_ p: String?) -> String {
        var p = p ?? ""
        while let last = p.last, ".,:;".contains(last) { p.removeLast() }
        if p.count <= 1 || p.count > 80 || ["/api", "/_", "/static/", "/assets/"].contains(where: { p.hasPrefix($0) }) || !p.matches(asset).isEmpty { return "" }
        return p
    }

    static func parse(_ url: URL) -> (JSON, [JSON]) {
        let st = ParseState(id: url.deletingPathExtension().lastPathComponent)
        guard let data = try? Data(contentsOf: url) else { return st.finish(dir: url.deletingLastPathComponent()) }
        st.feed(data)
        return st.finish(dir: url.deletingLastPathComponent())
    }

    /// The last saved copy of a session, even if the transcript has grown since. Lets the app show
    /// everything instantly on launch, then catch up in the background.
    static func loadCached(_ url: URL) -> Session? {
        let cacheFile = Paths.cache.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".json")
        guard let cached = readJSON(cacheFile) as? JSON, let sig = cached["sig"] as? [Any], sig.count == 3, (sig[0] as? Int) == cacheVersion,
              let cm = sig[1] as? Double, let meta = cached["meta"] as? JSON, let msgs = cached["messages"] as? [JSON] else { return nil }
        return Session(meta: meta, messages: msgs, blob: "", mtime: cm)
    }
    static func writeCache(_ url: URL, _ s: Session) {
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int) ?? 0
        writeJSON(["sig": [cacheVersion, s.mtime, size], "meta": s.meta, "messages": s.messages],
                  to: Paths.cache.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".json"))
    }

    /// Same cache files as the Python version (keyed by version + file time + size), so both stay fast.
    static func loadOrParse(_ url: URL) -> Session? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mdate = attrs[.modificationDate] as? Date, let size = attrs[.size] as? Int else { return nil }
        let mtime = mdate.timeIntervalSince1970
        let cacheFile = Paths.cache.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".json")
        if let cached = readJSON(cacheFile) as? JSON, let sig = cached["sig"] as? [Any], sig.count == 3,
           (sig[0] as? Int) == cacheVersion, let cm = sig[1] as? Double, abs(cm - mtime) < 1e-5, (sig[2] as? Int) == size,
           let meta = cached["meta"] as? JSON, let msgs = cached["messages"] as? [JSON] {
            return Session(meta: meta, messages: msgs, blob: "", mtime: mtime)
        }
        let (meta, msgs) = parse(url)
        writeJSON(["sig": [cacheVersion, mtime, size], "meta": meta, "messages": msgs], to: cacheFile)
        return Session(meta: meta, messages: msgs, blob: "", mtime: mtime)
    }
}

/// Reads a transcript line by line and can continue later from where it stopped (transcripts only grow),
/// so live sessions with huge files stay fast.
final class ParseState {
    var meta: JSON
    var messages: [JSON] = []
    var ports: [Int: (last: Int, count: Int)] = [:]
    var paths: [Int: String] = [:]
    var arts: [String: JSON] = [:], descs: [String: String] = [:], artCalls = Set<String>()
    var n = -1
    var offset = 0        // bytes consumed so far (always at a line boundary)

    static let kLocal = [Data("localhost:".utf8), Data("127.0.0.1:".utf8), Data("0.0.0.0:".utf8)]
    static let kArtifact = Data("\"Artifact\"".utf8), kPublished = Data("Published /".utf8)

    init(id: String) {
        meta = ["id": id, "cwd": NSNull(), "branch": NSNull(), "source": "terminal", "aiTitle": NSNull(), "customTitle": NSNull(),
                "firstPrompt": NSNull(), "started": NSNull(), "updated": NSNull(), "userTurns": 0, "cost": NSNull()]
    }

    /// Feed bytes starting at `offset`; only complete lines are consumed.
    func feed(_ data: Data) {
        guard let lastNL = data.lastIndex(of: 0x0A) else {
            if !data.isEmpty, data.last != 0x0A, offset == 0 { line(data); offset += data.count }  // a file without a trailing newline
            return
        }
        let complete = data[data.startIndex...lastNL]
        for lineData in complete.split(separator: 0x0A, omittingEmptySubsequences: false).dropLast() { line(lineData) }
        offset += complete.count
        let rest = data[(lastNL + 1)...]
        if !rest.isEmpty, rest.last == 0x7D /* } */ { line(rest); offset += rest.count }  // final line with no newline yet
    }

    private func line(_ lineData: Data) {
        n += 1
        if ParseState.kLocal.contains(where: { lineData.range(of: $0) != nil }), let line = String(data: lineData, encoding: .utf8) {
            for m in line.matches(Parser.localURL) {
                guard let p = line.group(m, 1).flatMap(Int.init), p >= 1024, p <= 65535, !Parser.notPages.contains(p) else { continue }
                ports[p] = (n, (ports[p]?.count ?? 0) + 1)
                let pp = Parser.pagePath(line.group(m, 2))
                if !pp.isEmpty { paths[p] = pp }
            }
        }
        let jsonData = lineData.count > 100_000 ? ParseState.stripImages(lineData) : lineData
        guard let d = (try? JSONSerialization.jsonObject(with: jsonData)) as? JSON else { return }
        let content = (d["message"] as? JSON)?["content"]
        if lineData.range(of: ParseState.kArtifact) != nil, let arr = content as? [Any] {
            for case let c as JSON in arr where c["type"] as? String == "tool_use" && c["name"] as? String == "Artifact" {
                if let id = c["id"] as? String { artCalls.insert(id) }
                let inp = c["input"] as? JSON ?? [:]
                if let f = nonEmpty(inp["file_path"] as? String), let desc = inp["description"], !"\(desc)".isEmpty { descs[f] = "\(desc)".prefixChars(200) }
            }
        }
        if !artCalls.isEmpty, lineData.range(of: ParseState.kPublished) != nil, let arr = content as? [Any] {
            for case let c as JSON in arr where c["type"] as? String == "tool_result" {
                guard let tid = c["tool_use_id"] as? String, artCalls.contains(tid) else { continue }
                let txt = (c["content"] as? String) ?? Parser.text(c["content"])
                for pm in txt.matches(Parser.published) {
                    guard let file = txt.group(pm, 1), let u = txt.group(pm, 2) else { continue }
                    var a = arts[u] ?? ["url": u, "file": file, "versions": 0]
                    a["file"] = file; a["versions"] = (a["versions"] as? Int ?? 0) + 1; a["n"] = n
                    a["desc"] = descs[file] ?? (a["desc"] as? String ?? "")
                    arts[u] = a
                }
            }
        }
        let t = d["type"] as? String
        if t == "ai-title" { if let v = nonEmpty(d["aiTitle"] as? String) { meta["aiTitle"] = v }; return }
        if t == "custom-title" { if let v = nonEmpty(d["customTitle"] as? String) { meta["customTitle"] = v }; return }
        if t == "cost-state" { meta["cost"] = d["totalCostUSD"] ?? NSNull(); return }
        guard t == "user" || t == "assistant", (d["isSidechain"] as? Bool) != true else { return }
        if let c = nonEmpty(d["cwd"] as? String), meta["cwd"] is NSNull { meta["cwd"] = c }
        if let b = nonEmpty(d["gitBranch"] as? String) { meta["branch"] = b }
        if d["entrypoint"] as? String == "claude-desktop" { meta["source"] = "desktop" }
        // Started by a script or schedule (claude -p, the Agent SDK), not by a person: kept apart under Automated.
        if let e = d["entrypoint"] as? String, e.hasPrefix("sdk-") { meta["source"] = "auto" }
        let ts = d["timestamp"] as? String
        if let ts, !ts.isEmpty {
            if meta["started"] is NSNull { meta["started"] = ts }
            meta["updated"] = ts
        }
        let body = Parser.text(content)
        let tsVal: Any = ts ?? NSNull()
        if t == "user" {
            if (d["isMeta"] as? Bool) == true { return }
            if (d["isCompactSummary"] as? Bool) == true {
                if !body.isEmpty { messages.append(["role": "summary", "text": body.prefixChars(20000), "ts": tsVal]) }
                return
            }
            let clean = Parser.cleanUser(body)
            if clean.isEmpty { return }
            meta["userTurns"] = (meta["userTurns"] as? Int ?? 0) + 1
            if meta["firstPrompt"] is NSNull, !clean.hasPrefix("/") { meta["firstPrompt"] = clean.prefixChars(300) }
            messages.append(["role": "user", "text": clean.prefixChars(20000), "ts": tsVal])
        } else {
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { messages.append(["role": "assistant", "text": trimmed.prefixChars(20000), "ts": tsVal]) }
        }
    }

    /// Screenshots are stored inline as huge base64 strings ("data":"iVBOR…"). Clutch never uses them, so blank
    /// them out before decoding the line; that's most of the work on big transcripts.
    static let kData = Data("\"data\":\"".utf8)
    static func stripImages(_ line: Data) -> Data {
        var out = Data(); out.reserveCapacity(min(line.count, 200_000))
        var i = line.startIndex
        while let r = line.range(of: kData, in: i..<line.endIndex) {
            out.append(line[i..<r.upperBound])
            var j = r.upperBound
            while j < line.endIndex, line[j] != 0x22 /* " */, line[j] != 0x5C /* \ */ { j += 1 }
            if j - r.upperBound < 2000 { out.append(line[r.upperBound..<j]) }  // short values aren't images: keep them
            i = j
        }
        out.append(line[i..<line.endIndex])
        return out
    }

    /// The finished view (doesn't change the state, so more lines can be fed later).
    func finish(dir: URL) -> (JSON, [JSON]) {
        var meta = self.meta
        if meta["cwd"] is NSNull {
            var name = dir.lastPathComponent
            while name.hasPrefix("-") { name.removeFirst() }
            meta["cwd"] = "/" + name.replacingOccurrences(of: "-", with: "/")
        }
        let ranked = ports.sorted { $0.value.last > $1.value.last }
        let multi = ranked.filter { $0.value.count >= 2 }.prefix(4).map { $0.key }
        meta["ports"] = multi.isEmpty ? Array(ranked.prefix(2).map { $0.key }) : Array(multi)
        meta["portCounts"] = Dictionary(uniqueKeysWithValues: ports.map { (String($0.key), $0.value.count) })
        meta["portPaths"] = Dictionary(uniqueKeysWithValues: paths.map { (String($0.key), $0.value) })
        meta["artifacts"] = arts.values.sorted { ($0["n"] as? Int ?? 0) > ($1["n"] as? Int ?? 0) }.prefix(8).map { a -> JSON in
            ["url": a["url"] ?? "", "file": a["file"] ?? "", "desc": a["desc"] ?? "", "versions": a["versions"] ?? 0]
        }
        return (meta, messages)
    }
}

// MARK: - The index of all sessions

final class Index {
    static let shared = Index()
    private let lock = NSLock()
    private var sessions: [String: Session] = [:]
    private var lastScan = 0.0
    private var states: [String: ParseState] = [:]   // sessions being followed as they grow

    private var cacheWritten: [String: Double] = [:]
    var all: [Session] { lock.lock(); defer { lock.unlock() }; return Array(sessions.values) }

    /// Launch: show the last saved copy of every session right away. Returns how many were found.
    @discardableResult
    func quickLoad() -> Int {
        let fm = FileManager.default
        var n = 0
        for dir in (try? fm.contentsOfDirectory(at: Paths.projects, includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "jsonl" {
                let sid = file.deletingPathExtension().lastPathComponent
                guard sid.matches(Parser.uuid).count == 1, self[sid] == nil, var s = Parser.loadCached(file), (s.meta["userTurns"] as? Int ?? 0) > 0 else { continue }
                s.blob = s.messages.compactMap { $0["text"] as? String }.joined(separator: "\n").lowercased()
                lock.lock(); sessions[sid] = s; lock.unlock()
                n += 1
            }
        }
        return n
    }
    subscript(id: String) -> Session? { lock.lock(); defer { lock.unlock() }; return sessions[id] }
    var cwds: Set<String> { Set(all.map { $0.cwd }) }

    /// Refresh from disk; only changed files are re-read.
    /// progress: (done, total) for files that need reading, so the interface can show how far along it is.
    func scan(force: Bool = false, progress: ((Int, Int) -> Void)? = nil) {
        if !force, Date().timeIntervalSince1970 - lastScan < 5 { return }
        lastScan = Date().timeIntervalSince1970
        var seen = Set<String>()
        let fm = FileManager.default
        var todo: [(URL, URL, String, Double)] = []
        for dir in (try? fm.contentsOfDirectory(at: Paths.projects, includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where file.pathExtension == "jsonl" {
                let sid = file.deletingPathExtension().lastPathComponent
                guard sid.matches(Parser.uuid).count == 1 else { continue }
                seen.insert(sid)
                let mtime = ((try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970) ?? 0
                if let existing = self[sid], abs(existing.mtime - mtime) < 1e-5 { continue }
                todo.append((dir, file, sid, mtime))
            }
        }
        for (i, (dir, file, sid, mtime)) in todo.enumerated() {
                progress?(i, todo.count)
                var parsed: Session?
                if let st = states[sid], let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int, size >= st.offset,
                   let fh = FileHandle(forReadingAtPath: file.path) {
                    // a file we've read before that only grew: read just the new lines
                    try? fh.seek(toOffset: UInt64(st.offset))
                    let more = fh.readDataToEndOfFile(); try? fh.close()
                    st.feed(more)
                    let (meta, msgs) = st.finish(dir: dir)
                    parsed = Session(meta: meta, messages: msgs, blob: "", mtime: mtime)
                } else if self[sid] != nil, let data = try? Data(contentsOf: file) {
                    // it changed since its saved copy: read it once fully, then keep following it
                    let st = ParseState(id: sid); st.feed(data); states[sid] = st
                    let (meta, msgs) = st.finish(dir: dir)
                    parsed = Session(meta: meta, messages: msgs, blob: "", mtime: mtime)
                    if let p = parsed { Parser.writeCache(file, p); cacheWritten[sid] = Date().timeIntervalSince1970 }
                } else {
                    parsed = Parser.loadOrParse(file)   // first look: the shared cache usually has it
                }
                guard var s = parsed, (s.meta["userTurns"] as? Int ?? 0) > 0 else { continue }
                // keep the saved copy of growing sessions fresh (every few minutes), so the next launch is instant
                if states[sid] != nil, Date().timeIntervalSince1970 - (cacheWritten[sid] ?? 0) > 300 { Parser.writeCache(file, s); cacheWritten[sid] = Date().timeIntervalSince1970 }
                s.blob = s.messages.compactMap { $0["text"] as? String }.joined(separator: "\n").lowercased()
                lock.lock(); sessions[sid] = s; lock.unlock()
        }
        progress?(todo.count, todo.count)
        lock.lock(); sessions = sessions.filter { seen.contains($0.key) }; lock.unlock()
    }
}

/// Until the person has seen why, Clutch Lab doesn't look inside project folders or talk to Terminal,
/// so a macOS permission pop-up never shows up without an explanation first.
enum Gate {
    static var folders = true
    static var terminal = true
}

/// Does a project folder still exist? If macOS privacy settings stop Clutch Lab from looking
/// (Documents, Desktop, iCloud… not allowed), assume it's still there rather than claiming it's gone.
func folderExists(_ path: String) -> Bool {
    if !Gate.folders { return true }
    var st = stat()
    if stat(path, &st) == 0 { return (st.st_mode & S_IFMT) == S_IFDIR }
    return errno == EPERM || errno == EACCES
}

// MARK: - Names

enum Names {
    static func folder(_ cwd: String) -> String { let n = (cwd as NSString).lastPathComponent; return n.isEmpty ? cwd : n }
    static func project(_ cwd: String) -> String { ((Store.shared.settings["projectNames"] as? JSON)?[cwd] as? String).flatMap(nonEmpty) ?? folder(cwd) }
    static func groupSkip() -> [String] {
        let h = Paths.home.path
        return ["/", "/Users", "/Volumes", h] + ["Documents", "Desktop", "Downloads", "Library", "Library/Mobile Documents",
                                              "Library/Mobile Documents/com~apple~CloudDocs", "Library/CloudStorage"].map { "\(h)/\($0)" }
    }
}

// MARK: - Running processes and shell helpers

/// Runs a helper program (ps, lsof, git, osascript, claude) and collects its output.
/// Uses posix_spawn + poll + waitpid directly: no run loops, no thread pool, nothing that can stall
/// when many checks run at once (Foundation's Process could wait seconds to notice a finished program).
@discardableResult
func run(_ exe: String, _ args: [String], timeout: Double = 30, stdin: Data? = nil, cwd: String? = nil, env extra: [String: String] = [:]) -> (code: Int32, out: String, err: String) {
    var env = ProcessInfo.processInfo.environment
    let h = Paths.home.path
    env["PATH"] = (["/usr/local/bin", "/opt/homebrew/bin", "\(h)/.local/bin", "\(h)/.claude/local", "/usr/bin", "/bin", "/usr/sbin", "/sbin"] + [env["PATH"] ?? ""]).joined(separator: ":")
    for (k, v) in extra { env[k] = v }

    var outP: [Int32] = [0, 0], errP: [Int32] = [0, 0], inP: [Int32] = [0, 0]
    guard pipe(&outP) == 0, pipe(&errP) == 0, pipe(&inP) == 0 else { return (-1, "", "pipe failed") }
    var fa: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&fa)
    defer { posix_spawn_file_actions_destroy(&fa) }
    posix_spawn_file_actions_adddup2(&fa, inP[0], 0)
    posix_spawn_file_actions_adddup2(&fa, outP[1], 1)
    posix_spawn_file_actions_adddup2(&fa, errP[1], 2)
    for fd in [inP[0], inP[1], outP[0], outP[1], errP[0], errP[1]] { posix_spawn_file_actions_addclose(&fa, fd) }
    if let cwd { posix_spawn_file_actions_addchdir_np(&fa, cwd) }
    var attr: posix_spawnattr_t?
    posix_spawnattr_init(&attr)
    defer { posix_spawnattr_destroy(&attr) }
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))

    let argv: [UnsafeMutablePointer<CChar>?] = ([exe] + args).map { strdup($0) } + [nil]
    let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
    var pid: pid_t = 0
    let rc = posix_spawn(&pid, exe, &fa, &attr, argv, envp)
    close(inP[0]); close(outP[1]); close(errP[1])
    if rc != 0 { close(inP[1]); close(outP[0]); close(errP[0]); return (-1, "", "couldn't start \(exe)") }

    // feed stdin (small: a summary prompt), then close it so the program sees the end
    if let stdin, !stdin.isEmpty {
        let fd = inP[1]
        let writer = Thread { stdin.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count { let n = write(fd, raw.baseAddress! + off, raw.count - off); if n <= 0 { break }; off += n }
        }; close(fd) }
        writer.start()
    } else { close(inP[1]) }

    var out = Data(), err = Data()
    var fds = [pollfd(fd: outP[0], events: Int16(POLLIN), revents: 0), pollfd(fd: errP[0], events: Int16(POLLIN), revents: 0)]
    var open = 2
    let deadline = Date().addingTimeInterval(timeout)
    var buf = [UInt8](repeating: 0, count: 65536)
    var timedOut = false
    while open > 0 {
        let left = deadline.timeIntervalSinceNow
        if left <= 0 { timedOut = true; break }
        let r = poll(&fds, nfds_t(fds.count), Int32(min(left, 1) * 1000))
        if r < 0 { if errno == EINTR { continue }; break }
        if r == 0 { continue }
        for i in 0..<fds.count where fds[i].fd >= 0 && fds[i].revents != 0 {
            let n = read(fds[i].fd, &buf, buf.count)
            if n > 0 { if i == 0 { out.append(contentsOf: buf[0..<n]) } else { err.append(contentsOf: buf[0..<n]) } }
            else { close(fds[i].fd); fds[i].fd = -1; open -= 1 }
        }
    }
    for f in fds where f.fd >= 0 { close(f.fd) }
    if timedOut { kill(pid, SIGTERM) }
    var status: Int32 = 0
    while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
    if timedOut { return (-2, "", "timed out") }
    let code: Int32 = (status & 0x7f) == 0 ? (status >> 8) & 0xff : -1
    return (code, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
}

final class Running {
    static let shared = Running()
    private var at = 0.0, data: [String: JSON] = [:]
    private let lock = NSLock()

    /// Claude Code writes ~/.claude/sessions/<pid>.json for each running session; confirm the pid is still a live `claude`.
    func sessions() -> [String: JSON] {
        lock.lock(); defer { lock.unlock() }
        if Date().timeIntervalSince1970 - at < 3 { return data }
        var procs: [Int: String] = [:]
        let ps = run("/bin/ps", ["-axo", "pid=,tty=,comm="], timeout: 5)
        // A slow or failed check must not make every session look closed: keep the last good answer.
        if ps.code != 0 { at = Date().timeIntervalSince1970; return data }
        for line in ps.out.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            let comm = String(parts.count == 3 ? parts[2] : "").trimmingCharacters(in: .whitespaces)  // ps pads columns with extra spaces
            if parts.count == 3, let pid = Int(parts[0]), (comm as NSString).lastPathComponent.hasPrefix("claude") { procs[pid] = String(parts[1]) }
        }
        var out: [String: JSON] = [:]
        for f in (try? FileManager.default.contentsOfDirectory(at: Paths.runDir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
            guard let d = readJSON(f) as? JSON, let pid = (d["pid"] as? Int) ?? Int("\(d["pid"] ?? "")"), let tty = procs[pid],
                  let sid = nonEmpty(d["sessionId"] as? String), (d["kind"] as? String ?? "interactive") == "interactive" else { continue }
            out[sid] = ["pid": pid, "tty": (tty.isEmpty || tty == "??") ? NSNull() : "/dev/" + tty,
                        "status": nonEmpty(d["status"] as? String) ?? "idle",
                        "where": d["entrypoint"] as? String == "claude-desktop" ? "desktop" : "terminal",
                        "name": nonEmpty(d["name"] as? String) ?? NSNull(),   // the @name other sessions use to message it
                        // when it started running or last changed status (ms): "active" even before a new message lands
                        "since": max((d["startedAt"] as? Double) ?? 0, (d["statusUpdatedAt"] as? Double) ?? 0) / 1000]
        }
        data = out; at = Date().timeIntervalSince1970
        return out
    }
}
