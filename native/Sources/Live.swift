import Foundation

// Everything that talks to Terminal.app: resuming, "Go to window", windows macOS reopened after a
// restart, questions a shell asks as a window starts, Focus, and Claude's own status word.
// Same behavior as the Python engine (server.py), which it replaces.

struct ClutchError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// The shell asked something as the window started. Clutch Lab never types blindly over it.
struct ShellQuestion: LocalizedError {
    let line: String, tty: String
    var options: [String] { Answers.options(line) }
    var risky: Bool { Answers.isRisky(line) }
    var label: String { Answers.label(line) }
    var errorDescription: String? {
        risky ? "Your shell is asking \(label). That looks sensitive, so Clutch Lab won’t answer it for you. Answer it in the Terminal window and your session will continue."
              : "Your shell is asking \(label) as the window starts. Answer below, or in the Terminal window, and Clutch Lab will pick up your session. This comes from your shell setup, not Clutch Lab."
    }
}

extension NSRegularExpression {
    func test(_ s: String) -> Bool { firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    func first(_ s: String) -> NSTextCheckingResult? { firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) }
}

func sleepSeconds(_ s: Double) { Thread.sleep(forTimeInterval: s) }
let now: () -> Double = { Date().timeIntervalSince1970 }

// MARK: - AppleScript

enum Terminal {
    // Always address Terminal by bundle id: other apps (e.g. Parallels' Windows "Terminal") share the name.
    static let tell = "tell application id \"com.apple.Terminal\""
    static let ttyRe = re("^/dev/ttys\\d{1,4}$")

    // Tabs are addressed by their tty: stable, unique, and works for windows with several tabs.
    // Fast: one request gets every tab's tty, then the match is found locally (asking tab by tab took
    // over a second with a dozen windows). Falls back to the slow walk if Terminal won't answer in bulk.
    static func forTab(_ body: [String]) -> [String] {
        // The window is held by its id, not its position: un-minimizing or raising a window reorders them, and
        // "window 5" would then point at a different window (which then got raised instead).
        ["on run argv", tell, "set L to {}", "set ids to {}", "try", "set ids to id of every window", "set L to tty of every tab of every window", "end try",
         "repeat with j from 1 to count of L", "set row to item j of L",
         "repeat with i from 1 to count of row",
         "if (item i of row) is (item 1 of argv) then", "set w to window id (item j of ids)", "set t to tab i of w"] + body + ["end if",
         "end repeat", "end repeat",
         "if L is {} then", "repeat with j from 1 to count of windows", "set w to window id (id of window j)",
         "repeat with i from 1 to count of tabs of w", "set t to tab i of w",
         "if tty of t is (item 1 of argv) then"] + body + ["end if", "end repeat", "end repeat", "end if",
         "return \"notfound\"", "end tell", "end run"]
    }
    static let openWindow = ["on run argv", tell, "activate", "set t to do script \"\"",
                             "if (item 1 of argv) is not \"\" then", "try", "set custom title of t to (item 1 of argv)", "end try", "end if", "return tty of t", "end tell", "end run"]
    static let readTab = forTab(["return (contents of tab i of w) as text"])
    static let typeInTab = forTab(["do script (item 2 of argv) in t", "return \"ok\""])
    static let focusTab = forTab(["set miniaturized of w to false", "set selected of t to true", "set index of w to 1",
                                  "if (count of argv) > 1 then", "try", "set custom title of t to (item 2 of argv)", "end try", "end if",
                                  "activate", "return \"ok\""])
    static let closeWindow = forTab(["if (count of tabs of w) > 1 then return \"tabs\"", "if busy of t then return \"busy\"", "close w", "return \"ok\""])
    static let historyTab = forTab(["return (history of t) as text"])
    static let raiseTab = forTab(["set selected of t to true", "set index of w to 1", "return \"ok\""])
    static let titleTab = forTab(["set custom title of t to (item 2 of argv)", "return \"ok\""])
    static let listWindows = ["on run argv", tell, "set out to \"\"", "set RS to (ASCII character 30)", "set US to (ASCII character 31)",
                              "set ids to id of every window", "set mins to miniaturized of every window", "set L to tty of every tab of every window",
                              "repeat with j from 1 to count of ids", "set ts to \"\"",
                              "repeat with x in (item j of L)", "set ts to ts & x & \",\"", "end repeat",
                              "set out to out & (item j of ids) & US & (item j of mins) & US & ts & RS",
                              "end repeat", "return out", "end tell", "end run"]
    static let listWindowsSlow = ["on run argv", tell, "set out to \"\"", "set RS to (ASCII character 30)", "set US to (ASCII character 31)",
                              "repeat with j from 1 to count of windows", "set w to window j",
                              "try", "set ts to \"\"",
                              "repeat with i from 1 to count of tabs of w", "set ts to ts & (tty of tab i of w) & \",\"", "end repeat",
                              "set out to out & (id of w) & US & (miniaturized of w) & US & ts & RS",
                              "end try", "end repeat", "return out", "end tell", "end run"]
    static let bringTabs = ["on run argv", tell, "set ids to id of every window", "set L to tty of every tab of every window",
                            "repeat with j from 1 to count of L", "set row to item j of L",
                            "repeat with i from 1 to count of row",
                            "if argv contains {item i of row} then", "set w to window id (item j of ids)",
                            "set miniaturized of w to false", "set selected of tab i of w to true", "set index of w to 1", "end if",
                            "end repeat", "end repeat", "activate", "return \"ok\"", "end tell", "end run"]
    /// Every tab's tty and whether something is running in it, in one request.
    static let tabsBusy = ["on run argv", tell, "set out to \"\"", "set RS to (ASCII character 30)", "set US to (ASCII character 31)",
                           "set L to tty of every tab of every window", "set B to busy of every tab of every window",
                           "repeat with j from 1 to count of L", "repeat with i from 1 to count of (item j of L)",
                           "set out to out & (item i of (item j of L)) & US & (item i of (item j of B)) & RS",
                           "end repeat", "end repeat", "return out", "end tell", "end run"]
    static let setMinimized = ["on run argv", tell, "set flag to ((item 1 of argv) is \"1\")",
                               "repeat with k from 2 to count of argv",
                               "try", "set w to (first window whose id is ((item k of argv) as integer))",
                               "set miniaturized of w to flag", "if not flag then set index of w to 1",
                               "end try", "end repeat", "if not flag then activate", "return \"ok\"", "end tell", "end run"]
    static let idleTabs = ["on run argv", tell, "set out to \"\"", "set RS to (ASCII character 30)", "set US to (ASCII character 31)",
                           "repeat with j from 1 to count of windows", "set w to window j", "set n to count of tabs of w",
                           "repeat with i from 1 to n", "set t to tab i of w", "if not (busy of t) then",
                           "set ct to \"\"", "try", "set ct to custom title of t", "end try",
                           "set wn to \"\"", "try", "set wn to name of w", "end try",
                           "set out to out & (tty of t) & US & ct & US & wn & US & i & US & n & US & ((contents of tab i of w) as text) & RS",   // not "contents of t": on a variable, AppleScript returns the tab itself
                           "end if", "end repeat", "end repeat", "return out", "end tell", "end run"]
    /// The end of the scrollback of the tabs named in argv. Restored windows can hold huge old conversations;
    /// the last part is all the matching needs, and sending less keeps the first check quick.
    static let tabHistories = ["on run argv", tell, "set out to \"\"", "set RS to (ASCII character 30)", "set US to (ASCII character 31)",
                               "repeat with j from 1 to count of windows", "repeat with i from 1 to count of tabs of window j",
                               "set tt to tty of tab i of window j",
                               "if argv contains {tt} then", "set h to (history of tab i of window j) as text",
                               "if (length of h) > 60000 then set h to text -60000 thru -1 of h",
                               "set out to out & tt & US & h & RS", "end if",
                               "end repeat", "end repeat", "return out", "end tell", "end run"]
    /// The screens of the tabs named in argv (by tty). Only tabs that matter are read, so Terminal does less work.
    static let allTabs = ["on run argv", tell, "set out to \"\"", "set RS to (ASCII character 30)", "set US to (ASCII character 31)",
                          "set L to tty of every tab of every window",
                          "repeat with j from 1 to count of L", "set row to item j of L", "repeat with i from 1 to count of row",
                          "set tt to item i of row",
                          "if argv contains {tt} then set out to out & tt & US & ((contents of tab i of window j) as text) & RS",
                          "end repeat", "end repeat", "return out", "end tell", "end run"]

    /// Is Terminal open? Background scans skip it otherwise, so Clutch Lab never launches Terminal by itself.
    static var isRunning: Bool { Gate.terminal && run("/usr/bin/pgrep", ["-x", "Terminal"], timeout: 3).code == 0 }

    @discardableResult
    static func osa(_ lines: [String], _ argv: [String] = [], timeout: Double = 30) throws -> String {
        var args: [String] = []
        for l in lines { args += ["-e", l] }
        let r = run("/usr/bin/osascript", args + argv, timeout: timeout)
        if r.code == -2 {
            throw ClutchError("Terminal didn't respond. macOS may be showing a pop-up asking to let Clutch Lab control Terminal. Look for it (it can hide behind windows), click OK, then try again.")
        }
        if r.code != 0 {
            let err = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
            if err.contains("-1743") || err.contains("Not authorized") {
                throw ClutchError("macOS is blocking Clutch Lab from controlling Terminal. Open System Settings → Privacy & Security → Automation, find Clutch Lab, and switch on “Terminal”. Then try again.")
            }
            if err.contains("-600") || err.contains("-10810") { throw ClutchError("Terminal couldn't be launched. Open the Terminal app once, then try again.") }
            throw ClutchError("Terminal said: \(err.isEmpty ? "unknown error" : err)")
        }
        return r.out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func lastLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?.trimmingCharacters(in: .whitespaces) ?? ""
    }
    /// The last line written since macOS reopened the window. Old conversation text above "[Restored …]" isn't the
    /// shell talking (a line from it ending in "?" once looked like a question). Empty means the shell hasn't started yet.
    static func liveLastLine(_ text: String) -> String {
        guard let r = text.range(of: "[Restored ", options: .backwards) else { return lastLine(text) }
        let after = text[r.upperBound...]
        guard let nl = after.firstIndex(of: "\n") else { return "" }
        return lastLine(String(after[after.index(after: nl)...]))
    }

    // A question still waiting (the line must END with it), and a real shell prompt.
    static let questionRe = re("(\\?\\s*$)|(\\[y/?n\\]\\s*$)|(\\(y/n\\)\\s*:?\\s*$)|((password|passphrase|passcode|pin)\\b[^\\n]*:\\s*$)", .caseInsensitive)
    static let promptRe = re("[%$#❯›>»➜→λ∴▶❱⟩]\\s*$")
    static let compinitRe = re("insecure directories", .caseInsensitive)
    static let mangledRe = re("(permission denied: /|command not found: |no such file or directory: |parse error)", .caseInsensitive)

    /// Wait until the tab shows a real prompt (or a question) and has stopped changing.
    static func waitSettled(_ tty: String, timeout: Double = 10) throws -> String {
        let deadline = now() + timeout
        var prev: String?, stable = 0
        while now() < deadline {
            sleepSeconds(0.3)
            let out = try osa(readTab, [tty], timeout: 10)
            if out == "notfound" { throw ClutchError("That Terminal window was closed.") }
            let last = liveLastLine(out)
            stable = (!last.isEmpty && last == prev) ? stable + 1 : 0
            prev = last
            if (promptRe.test(last) || questionRe.test(last)) && stable >= 2 { return last }
        }
        return prev ?? ""
    }

    struct Window { let id: String; let mini: Bool; let ttys: [String] }
    /// tty -> busy, for every open tab.
    static func busyTabs() throws -> [String: Bool] {
        var out: [String: Bool] = [:]
        for rec in try osa(tabsBusy).components(separatedBy: "\u{1e}") {
            let p = rec.components(separatedBy: "\u{1f}")
            if p.count == 2 { out[p[0].trimmingCharacters(in: .whitespacesAndNewlines)] = p[1].trimmingCharacters(in: .whitespaces) == "true" }
        }
        return out
    }
    static func windows() throws -> [Window] {
        let raw: String; if let fast = try? osa(listWindows) { raw = fast } else { raw = try osa(listWindowsSlow) }
        return raw.components(separatedBy: "\u{1e}").compactMap { rec in
            let p = rec.components(separatedBy: "\u{1f}")
            guard p.count == 3, Int(p[0].trimmingCharacters(in: .whitespaces)) != nil else { return nil }
            return Window(id: p[0].trimmingCharacters(in: .whitespaces), mini: p[1].trimmingCharacters(in: .whitespaces) == "true",
                          ttys: p[2].split(separator: ",").map(String.init).filter { !$0.isEmpty })
        }
    }
}

// MARK: - Remembered answers to startup questions

enum Answers {
    static let riskyRe = re("password|passphrase|passcode|\\bpin\\b|sudo|token|secret|api key|delete|remove|erase|overwrite|destroy|wipe|format|uninstall|reset|pay|purchase|credit|confirm your", .caseInsensitive)
    static let known: [(NSRegularExpression, String)] = [
        (Terminal.compinitRe, "zsh’s “Ignore insecure directories?” check"),
        (re("oh.my.zsh.*update|update oh my zsh", .caseInsensitive), "Oh My Zsh’s update question"),
    ]
    static func sig(_ line: String) -> String {
        let t = line.lowercased().replacingOccurrences(of: "\\d+", with: "#", options: .regularExpression)
        return t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces).prefixChars(200)
    }
    static func options(_ line: String) -> [String] {
        var found: [String] = []
        for m in line.matches(re("\\[([A-Za-z0-9])/([A-Za-z0-9])\\]|\\(([A-Za-z0-9])/([A-Za-z0-9])\\)")) {
            for i in 1...4 { if let g = line.group(m, i) { found.append(g) } }
        }
        for m in line.matches(re("\\[([A-Za-z0-9])\\]")) { if let g = line.group(m, 1) { found.append(g) } }
        var out: [String] = []
        for o in found where !out.contains(o.lowercased()) { out.append(o.lowercased()) }
        return out
    }
    static func label(_ line: String) -> String {
        for (rx, l) in known where rx.test(line) { return l }
        return "“\(line.trimmingCharacters(in: .whitespaces).prefixChars(90))”"
    }
    static func isRisky(_ line: String) -> Bool { riskyRe.test(line) }
    static var rules: [JSON] { (Store.shared.settings["answerRules"] as? [JSON]) ?? [] }
    static func find(_ line: String, cwd: String) -> JSON? {
        if isRisky(line) { return nil }
        let s = sig(line)
        return rules.first { ($0["sig"] as? String) == s && ["all", cwd].contains($0["scope"] as? String ?? "") }
    }
    @discardableResult
    static func add(_ line: String, answer: String, scope: String) throws -> JSON {
        let a = answer.lowercased()
        if isRisky(line) || !options(line).contains(a) { throw ClutchError("Clutch Lab won’t remember an answer to that question.") }
        let s = sig(line)
        let rule: JSON = ["id": String(format: "%08x", UInt32.random(in: 0...UInt32.max)), "sig": s, "question": line.trimmingCharacters(in: .whitespaces).prefixChars(200),
                          "label": label(line), "answer": a, "scope": scope, "at": now()]
        Store.shared.updateSettings { st in
            var r = (st["answerRules"] as? [JSON]) ?? []
            r.removeAll { ($0["sig"] as? String) == s && ($0["scope"] as? String) == scope }
            r.append(rule); st["answerRules"] = r
        }
        Store.shared.save()
        return rule
    }
    static func remove(_ id: String) {
        Store.shared.updateSettings { st in st["answerRules"] = ((st["answerRules"] as? [JSON]) ?? []).filter { ($0["id"] as? String) != id } }
        Store.shared.save()
    }
}

// MARK: - Live: restored windows, attention, resume, focus

struct HomeTab {
    var tty: String, ctitle: String, window: String, tab: Int, tabs: Int
    var restoredAt: String?, folder: String?, claude: Bool
    var sid: String?, how: String?, candidates: [String] = []
    var key: String { "\(tty)|\(restoredAt ?? (window.isEmpty ? "" : window))" }
}

/// A toast-worthy thing done on the person's behalf.
struct LiveNote { let at: Double; let text: String; var change = false; var suggest: (id: String, folder: String)? = nil }

final class Live {
    static let shared = Live()
    private let lock = NSLock()
    private let homesLock = NSLock()
    private var homesAt = 0.0
    // What the app shows while it looks for windows to restore: under way, done, or why it couldn't.
    private(set) var homesChecked = false
    private(set) var homesChecking = false
    private(set) var homesWindows = 0
    private(set) var homesProblem: String?
    var onHomesChange: (() -> Void)?
    private func status(checking: Bool, windows: Int, problem: String?) {
        homesChecking = checking; homesWindows = windows; homesProblem = problem
        if !checking { homesChecked = true }
        onHomesChange?()
    }
    private(set) var tabs: [HomeTab] = []
    private var pending: [String: String] = [:]     // tty -> session we still mean to resume there
    private var notes: [LiveNote] = []
    private var suggestions: [String: JSON] = [:]

    // MARK: notes
    func note(_ text: String, change: Bool = false, suggest: (String, String)? = nil) {
        lock.lock(); notes.append(LiveNote(at: now(), text: text, change: change, suggest: suggest.map { (id: $0.0, folder: $0.1) })); if notes.count > 30 { notes.removeFirst(notes.count - 30) }; lock.unlock()
    }
    func notes(since: Double) -> [LiveNote] { lock.lock(); defer { lock.unlock() }; return notes.filter { $0.at > since } }
    func takeSuggestion(_ id: String) -> JSON? { lock.lock(); defer { lock.unlock() }; return suggestions.removeValue(forKey: id) }
    private func pendingFor(_ tty: String) -> String? { lock.lock(); defer { lock.unlock() }; return pending[tty] }
    private func pendingTtys() -> [String] { lock.lock(); defer { lock.unlock() }; return Array(pending.keys) }
    private func setPending(_ tty: String, _ sid: String?) { lock.lock(); pending[tty] = sid; lock.unlock() }

    // MARK: restored windows

    static func norm(_ t: String) -> String {
        t.replacingOccurrences(of: "[*`#>|]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).lowercased()
    }
    static func fingerprints(_ s: Session) -> [String] {
        var out: [String] = []
        for m in s.messages.reversed() where (m["role"] as? String) == "assistant" {
            for line in (m["text"] as? String ?? "").components(separatedBy: .newlines) {
                let words = norm(line).trimmingCharacters(in: CharacterSet(charactersIn: " -")).split(separator: " ")
                if words.count >= 8 { out.append(words.prefix(7).joined(separator: " ")) }
                if out.count >= 14 { return out }
            }
        }
        return out
    }
    static let promptLine = re("^\\s*\\S+@\\S+ (.+?) [%$#](?:\\s|$)")
    static func tabFolder(_ hist: String) -> String? {
        for line in hist.components(separatedBy: "\n").suffix(400).reversed() {
            if let m = promptLine.first(line), let g = line.group(m, 1) { return g.trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    /// Work out which session each idle Terminal tab used to hold. Sure matches (title Clutch Lab set,
    /// the session id on screen, several of Claude's sentences) and best guesses by folder.
    @discardableResult
    func findHomes(force: Bool = false) -> [String: String] {
        homesLock.lock(); defer { homesLock.unlock() }
        #if CLUTCH_DEV
        if testFrozen { return LiveState.shared.homes }
        #endif
        if !force && now() - homesAt < 20 { return LiveState.shared.homes }
        var raw = ""
        if Terminal.isRunning {
            // The first look tells the app it's under way, so nobody mistakes "still checking" for "nothing to restore".
            if !homesChecked {
                let n = Int((try? Terminal.osa([Terminal.tell, "count windows", "end tell"], timeout: 10)) ?? "") ?? 0
                status(checking: true, windows: n, problem: nil)
            }
            do { raw = try Terminal.osa(Terminal.idleTabs, timeout: homesChecked ? 30 : 120); homesProblem = nil }
            catch {
                homesProblem = (error as? ClutchError)?.message ?? "Couldn't read your Terminal windows."
                // Keep what we knew: a slow or failed read must not make every window look gone.
                if homesChecked { status(checking: false, windows: homesWindows, problem: homesProblem); return LiveState.shared.homes }
            }
        } else { homesProblem = nil }
        var found: [(HomeTab, String)] = []
        let sizeRe = re("\\s*—\\s*\\d+×\\d+\\s*$"), restoredRe = re("\\[Restored ([^\\]]{6,40})\\]")
        for rec in raw.components(separatedBy: "\u{1e}") {
            let p = rec.components(separatedBy: "\u{1f}")
            guard p.count >= 6, Terminal.ttyRe.test(p[0].trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
            let hist = p[5...].joined(separator: "\u{1f}")
            var wname = p[2].trimmingCharacters(in: .whitespaces)
            wname = sizeRe.stringByReplacingMatches(in: wname, range: NSRange(wname.startIndex..., in: wname), withTemplate: "")
            let restored = hist.matches(restoredRe).last.flatMap { hist.group($0, 1) }
            let ct = p[1].trimmingCharacters(in: .whitespaces)
            let t = HomeTab(tty: p[0].trimmingCharacters(in: .whitespacesAndNewlines), ctitle: ct, window: wname, tab: Int(p[3]) ?? 1, tabs: Int(p[4]) ?? 1,
                            restoredAt: restored, folder: Live.tabFolder(hist),
                            claude: hist.lowercased().contains("claude") || wname.contains("Claude Code") || ct.hasPrefix("✳"))
            found.append((t, Live.norm(hist)))
        }
        let running = Running.shared.sessions()
        let items = Index.shared.all.filter { running[$0.id] == nil }
        let marks: [(id: String, title: String, fps: [String])] = items.map { s in
            let st = (Store.shared.get(s.id) as? JSON) ?? [:]
            let title = (nonEmpty(st["name"] as? String) ?? nonEmpty(s.meta["customTitle"] as? String) ?? (s.meta["aiTitle"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            return (s.id, title, Live.fingerprints(s))
        }
        func scoreAll() -> [(String, String, Int)] {
            var out: [(String, String, Int)] = []
            for m in marks {
                for (t, n) in found {
                    var score = 0
                    if !m.title.isEmpty && t.ctitle == m.title { score += 6 }
                    if n.contains(m.id) { score += 10 }
                    let hits = m.fps.filter { n.contains($0) }.count
                    if hits >= 2 { score += 5 * hits }
                    if score > 0 { out.append((m.id, t.tty, score)) }
                }
            }
            return out
        }
        var scores = scoreAll()
        // The screen is usually enough. Only Claude windows it couldn't place get their scrollback read, and only its end.
        let placed = Set(scores.map { $0.1 })
        // (Windows macOS reopened count too: Claude's name may have scrolled off their screen.)
        let need = found.filter { ($0.0.claude || $0.0.restoredAt != nil) && !placed.contains($0.0.tty) }.map { $0.0.tty }
        if !need.isEmpty, let more = try? Terminal.osa(Terminal.tabHistories, need, timeout: homesChecked ? 30 : 90) {
            var hist: [String: String] = [:]
            for rec in more.components(separatedBy: "\u{1e}") {
                let p = rec.components(separatedBy: "\u{1f}")
                if p.count >= 2 { hist[p[0].trimmingCharacters(in: .whitespacesAndNewlines)] = p[1...].joined(separator: "\u{1f}") }
            }
            for i in found.indices {
                guard let h = hist[found[i].0.tty] else { continue }
                var t = found[i].0
                t.folder = Live.tabFolder(h) ?? t.folder
                t.restoredAt = h.matches(restoredRe).last.flatMap { h.group($0, 1) } ?? t.restoredAt
                t.claude = t.claude || h.lowercased().contains("claude")
                found[i] = (t, Live.norm(h))
            }
            scores = scoreAll()
        }
        var mapping: [String: String] = [:], used = Set<String>()
        for (sid, tty, _) in scores.sorted(by: { $0.2 > $1.2 }) where mapping[sid] == nil && !used.contains(tty) { mapping[sid] = tty; used.insert(tty) }
        let byTty = Dictionary(uniqueKeysWithValues: mapping.map { ($0.value, $0.key) })
        var taken = Set(mapping.keys)
        var out: [HomeTab] = []
        for (t0, _) in found {
            var t = t0
            var cands: [String] = []
            if let f = t.folder, f != "~" {
                cands = items.filter { Names.folder($0.cwd) == f }.sorted { ($0.meta["updated"] as? String ?? "") > ($1.meta["updated"] as? String ?? "") }.map { $0.id }
            }
            t.candidates = Array(cands.prefix(8))
            if let sid = byTty[t.tty] { t.sid = sid; t.how = "sure" }
            else if t.claude, !cands.isEmpty, let g = cands.first(where: { !taken.contains($0) }) { t.sid = g; t.how = "folder"; taken.insert(g) }
            out.append(t)
        }
        lock.lock(); tabs = out; lock.unlock()
        LiveState.shared.homes = mapping
        homesAt = now()
        refreshWindowTabs()
        status(checking: false, windows: homesWindows, problem: homesProblem)
        return mapping
    }

    var homeTabs: [HomeTab] { lock.lock(); defer { lock.unlock() }; return tabs }
    /// Drop a window from what we know right away (closed or restored), so the Restore banner updates now
    /// instead of after the next full check of every window.
    func forgetTab(_ tty: String) {
        lock.lock(); tabs.removeAll { $0.tty == tty }; lock.unlock()
        LiveState.shared.homes = LiveState.shared.homes.filter { $0.value != tty }
    }
    #if CLUTCH_DEV
    /// Screenshot tests only: pretend these windows came back after a restart.
    var testFrozen = false   // snapshot tool: keep the pretend windows, don't re-read Terminal
    func testTabs(_ t: [HomeTab]) { lock.lock(); tabs = t; lock.unlock(); homesChecked = true; testFrozen = true }
    #endif
    var leftAlone: Set<String> { Set((Store.shared.settings["leftAlone"] as? [String]) ?? []) }
    func restorable() -> [HomeTab] {
        let runTtys = Set(Running.shared.sessions().values.compactMap { $0["tty"] as? String })
        return homeTabs.filter { ($0.claude || $0.sid != nil) && !runTtys.contains($0.tty) }
    }
    var restorableCount: Int { let a = leftAlone; return restorable().filter { !a.contains($0.key) }.count }

    // MARK: needs attention + Claude's status word

    static let permissionRe = re("Do you want to (proceed|make this edit|create|allow|run|overwrite|delete)|❯\\s*1\\.\\s*Yes|\\(y/n\\)", .caseInsensitive)
    static let activityRe = re("^\\s*\\S\\s+([A-Z][a-z]{2,20})(?:…|\\.\\.\\.)\\s*\\(([^)]*)\\)")

    func scanAttention() {
        // Only tabs where Claude runs, or where Clutch Lab is reopening a session, can need you.
        let watch = Set(Running.shared.sessions().values.compactMap { $0["tty"] as? String })
            .union(LiveState.shared.homes.values).union(pendingTtys())
        guard !watch.isEmpty, Terminal.isRunning, let raw = try? Terminal.osa(Terminal.allTabs, Array(watch), timeout: 20) else {
            LiveState.shared.attention = Running.shared.sessions().filter { ($0.value["status"] as? String) == "waiting" }
                .mapValues { ["kind": "claude", "text": "Claude is waiting for your answer or approval.", "tty": $0["tty"] ?? NSNull()] }
            return
        }
        var screens: [String: String] = [:]
        for rec in raw.components(separatedBy: "\u{1e}") {
            let p = rec.components(separatedBy: "\u{1f}")
            if p.count >= 2, Terminal.ttyRe.test(p[0].trimmingCharacters(in: .whitespacesAndNewlines)) { screens[p[0].trimmingCharacters(in: .whitespacesAndNewlines)] = p[1...].joined(separator: "\u{1f}") }
        }
        let running = Running.shared.sessions()
        var byTty: [String: String] = [:]
        for (sid, r) in running { if let t = r["tty"] as? String { byTty[t] = sid } }
        let homesRev = Dictionary(LiveState.shared.homes.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        var found: [String: JSON] = [:]
        var activity = LiveState.shared.activity
        for (sid, r) in running where (r["status"] as? String) == "waiting" {
            found[sid] = ["kind": "claude", "text": "Claude is waiting for your answer or approval.", "tty": r["tty"] ?? NSNull()]
        }
        for (tty, screen) in screens {
            let lines = screen.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let last = lines.last?.trimmingCharacters(in: .whitespaces) ?? ""
            if let sid = byTty[tty] {
                var verb: JSON?
                for l in lines.suffix(10).reversed() {
                    if let m = Live.activityRe.first(l), let v = l.group(m, 1) {
                        let el = (l.group(m, 2) ?? "").components(separatedBy: "·").first?.trimmingCharacters(in: .whitespaces) ?? ""
                        verb = ["verb": v, "elapsed": el.range(of: "^[\\dhms ]{1,12}$", options: .regularExpression) != nil ? el : "", "at": now()]
                        break
                    }
                }
                activity[sid] = verb
                let tail = lines.suffix(14).joined(separator: "\n")
                if Live.permissionRe.test(tail) && found[sid] == nil {
                    let q = lines.suffix(14).reversed().first { $0.contains("?") }?.trimmingCharacters(in: .whitespaces) ?? "Claude is asking for permission."
                    found[sid] = ["kind": "claude", "text": q.prefixChars(200), "tty": tty]
                }
                continue
            }
            if let sid = pendingFor(tty) ?? homesRev[tty], Terminal.questionRe.test(last) {
                let cwd = Index.shared[sid]?.cwd ?? ""
                found[sid] = ["kind": "shell", "text": last.prefixChars(200), "tty": tty, "label": Answers.label(last),
                              "options": Answers.options(last), "risky": Answers.isRisky(last),
                              "remembered": Answers.find(last, cwd: cwd) != nil, "compinit": Terminal.compinitRe.test(last)]
            }
        }
        LiveState.shared.attention = found
        LiveState.shared.activity = activity
    }

    // MARK: resuming

    private func title(_ sid: String) -> String { Index.shared[sid].map { Views.session($0)["title"] as? String ?? "" } ?? "" }
    private func command(_ sid: String) -> String { Views.resumeCommand(["cwd": Index.shared[sid]?.cwd ?? "", "id": sid]) }

    private func typeResume(_ sid: String, _ tty: String) throws {
        if let p = pendingFor(tty), p != sid { return }
        setPending(tty, nil)
        try Terminal.osa(Terminal.typeInTab, [tty, command(sid)])
        // Check it took: if the start got eaten by a late prompt, retry once on a clean prompt.
        sleepSeconds(2)
        let tail = ((try? Terminal.osa(Terminal.readTab, [tty], timeout: 10)) ?? "").components(separatedBy: "\n").suffix(4).joined(separator: "\n")
        if Terminal.mangledRe.test(tail), let last = try? Terminal.waitSettled(tty), Terminal.promptRe.test(last), !Terminal.questionRe.test(last) {
            try Terminal.osa(Terminal.typeInTab, [tty, command(sid)])
        }
        var h = LiveState.shared.homes; h.removeValue(forKey: sid); LiveState.shared.homes = h
        forgetTab(tty)
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { self.findHomes(force: true) }
    }

    private func watchQuestion(_ sid: String, _ tty: String, question: String) {
        let cwd = Index.shared[sid]?.cwd ?? ""
        let deadline = now() + 300
        while now() < deadline && pendingFor(tty) == sid {
            sleepSeconds(1.5)
            guard let out = try? Terminal.osa(Terminal.readTab, [tty], timeout: 10), out != "notfound" else { break }
            let last = Terminal.liveLastLine(out)
            if !last.isEmpty && !Terminal.questionRe.test(last) {
                if !question.isEmpty && !Answers.isRisky(question) && Answers.find(question, cwd: cwd) == nil,
                   let m = re(NSRegularExpression.escapedPattern(for: question.trimmingCharacters(in: .whitespaces)) + "\\s*([A-Za-z0-9])").first(out),
                   let a = out.group(m, 1)?.lowercased(), Answers.options(question).contains(a) {
                    let id = UUID().uuidString.lowercased()
                    lock.lock(); suggestions[id] = ["question": question.trimmingCharacters(in: .whitespaces), "answer": a, "cwd": cwd, "at": now()]; lock.unlock()
                    note("You answered “\(a)” to \(Answers.label(question)). Remember it for next time?", suggest: (id, Names.project(cwd)))
                }
                guard let l2 = try? Terminal.waitSettled(tty, timeout: 6) else { break }
                if !Terminal.questionRe.test(l2) && pendingFor(tty) == sid { try? typeResume(sid, tty) }
                return
            }
        }
        setPending(tty, nil)
    }

    /// Resume a session in Terminal, in the right folder, without duplicates: its restored window if
    /// there is one, else a new window. Waits for the shell to settle before typing.
    @discardableResult
    func openInTerminal(_ sid: String, tty given: String? = nil, answer: String? = nil) throws -> (notices: [String], where: String) {
        guard let s = Index.shared[sid] else { throw ClutchError("That session couldn’t be found.") }
        guard folderExists(s.cwd) else { throw ClutchError("Folder no longer exists: \(s.cwd)") }
        let ttl = title(sid)
        var notices: [String] = [], whereTo = "new", tty = given ?? ""
        if given == nil {
            // Your session name goes on the tab only if you said yes (asked the first time you rename a session).
            if let home = knownHome(sid), (try? Terminal.osa(Terminal.focusTab, nameTabs ? [home, ttl] : [home])) == "ok" { tty = home; whereTo = "home" }
            else { tty = try Terminal.osa(Terminal.openWindow, [nameTabs ? ttl : ""]) }
            front(tty)
        } else if knownHome(sid) == given { whereTo = "home" }
        guard Terminal.ttyRe.test(tty) else { throw ClutchError("Couldn't find the new Terminal window.") }
        if let answer { setPending(tty, nil); try Terminal.osa(Terminal.typeInTab, [tty, answer]) }
        var last = try Terminal.waitSettled(tty)
        for _ in 0..<4 {
            guard Terminal.questionRe.test(last), let rule = Answers.find(last, cwd: s.cwd), let a = rule["answer"] as? String else { break }
            try Terminal.osa(Terminal.typeInTab, [tty, a])
            let scope = (rule["scope"] as? String) == "all" ? "every session" : "the \(Names.project(rule["scope"] as? String ?? "")) folder"
            let msg = "Answered “\(a)” to \(rule["label"] as? String ?? "a question") for you (remembered for \(scope))."
            if !notices.contains(msg) { notices.append(msg); note(msg, change: true) }
            last = try Terminal.waitSettled(tty)
        }
        if Terminal.questionRe.test(last) || !Terminal.promptRe.test(last) {
            setPending(tty, sid)
            let q = Terminal.questionRe.test(last) ? last : ""
            DispatchQueue.global().async { self.watchQuestion(sid, tty, question: q) }
            throw ShellQuestion(line: last.isEmpty ? "(the window is still starting)" : last, tty: tty)
        }
        try typeResume(sid, tty)
        note("Resumed “\(ttl.prefixChars(60))” \(whereTo == "home" ? "in its original window" : "in a new window")")
        return (notices, whereTo)
    }

    /// Resume after the person picked an answer to a startup question inside Clutch Lab.
    func resumeAnswering(_ sid: String, tty: String, answer: String, remember: String) throws -> (notices: [String], where: String) {
        guard Terminal.ttyRe.test(tty) else { throw ClutchError("That window isn’t open anymore.") }
        let last = Terminal.lastLine((try? Terminal.osa(Terminal.readTab, [tty], timeout: 10)) ?? "")
        let a = answer.lowercased()
        if !Terminal.questionRe.test(last) || Answers.isRisky(last) || !Answers.options(last).contains(a) {
            throw ClutchError("That question isn't waiting anymore, or Clutch Lab can't answer it.")
        }
        if remember == "folder" || remember == "all" { try Answers.add(last, answer: a, scope: remember == "all" ? "all" : (Index.shared[sid]?.cwd ?? "")) }
        return try openInTerminal(sid, tty: tty, answer: a)
    }

    /// The window this session used to live in, from the last background check: instant, no re-reading every
    /// window. Only looks fresh if nothing has been checked yet.
    func knownHome(_ sid: String) -> String? {
        if let t = LiveState.shared.homes[sid] { return t }
        return homesChecked ? nil : findHomes()[sid]
    }

    /// Show your names on Terminal tabs? nil = not asked yet. Claude may replace the label while it runs.
    var nameTabs: Bool { (Store.shared.settings["tabNames"] as? Bool) == true }
    /// Put a session's name on its tab, if it has one open (live, or its reopened window). Only the label changes.
    func labelTab(_ sid: String, _ name: String) {
        guard let t = (Running.shared.sessions()[sid]?["tty"] as? String) ?? LiveState.shared.homes[sid], Terminal.ttyRe.test(t) else { return }
        _ = try? Terminal.osa(Terminal.titleTab, [t, name])
    }

    /// "Show window": bring a session's old (reopened) window forward without starting anything in it.
    func showHome(_ sid: String) throws {
        guard let t = knownHome(sid) else { throw ClutchError("Its old window isn’t open anymore. Use Open & continue to pick it up in a new one.") }
        if try Terminal.osa(Terminal.focusTab, [t]) != "ok" { throw ClutchError("Its old window isn’t open anymore. Use Open & continue to pick it up in a new one.") }
        front(t)
    }

    /// "Go to window": bring a live session's Terminal tab to the front.
    func focus(_ sid: String) throws {
        var tty = Running.shared.sessions()[sid]?["tty"] as? String
        let whereRun = Running.shared.sessions()[sid]?["where"] as? String
        if Running.shared.sessions()[sid] == nil { tty = LiveState.shared.attention[sid]?["tty"] as? String }
        if whereRun == "desktop" { throw ClutchError("This session is running in the Claude Desktop app. Switch to it there.") }
        guard let t = tty else { throw ClutchError("That session isn't running anymore.") }
        if try Terminal.osa(Terminal.focusTab, [t]) != "ok" { throw ClutchError("It's running, but not in a Terminal tab (maybe iTerm, VS Code or another app).") }
        front(t)
    }

    /// Answer a startup question from inside Clutch Lab (Needs attention).
    func answer(_ sid: String, tty: String, answer: String, remember: String) throws {
        guard let att = LiveState.shared.attention[sid], (att["tty"] as? String) == tty, (att["kind"] as? String) == "shell", Terminal.ttyRe.test(tty) else {
            throw ClutchError("Nothing to answer there anymore.")
        }
        let a = answer.lowercased()
        if (att["risky"] as? Bool) == true || !((att["options"] as? [String]) ?? []).contains(a) { throw ClutchError("Clutch Lab won’t answer that one for you. Answer it in the window.") }
        if remember == "folder" || remember == "all", let cwd = Index.shared[sid]?.cwd { try Answers.add(att["text"] as? String ?? "", answer: a, scope: remember == "all" ? "all" : cwd) }
        try Terminal.osa(Terminal.typeInTab, [tty, a])
        var m = LiveState.shared.attention; m.removeValue(forKey: sid); LiveState.shared.attention = m
        if pendingFor(tty) == nil, Running.shared.sessions()[sid] == nil {
            DispatchQueue.global().async { _ = try? self.openInTerminal(sid, tty: tty) }
        }
    }

    func addSuggestedRule(_ id: String, scope: String) throws {
        guard let s = takeSuggestion(id), now() - (s["at"] as? Double ?? 0) < 3600 else { throw ClutchError("That suggestion has expired. You’ll be offered it again next time.") }
        try Answers.add(s["question"] as? String ?? "", answer: s["answer"] as? String ?? "", scope: scope == "all" ? "all" : (s["cwd"] as? String ?? ""))
    }

    static let askPreviewText = "What's the local preview URL for this project? If it isn't running, please start it so I can open it in my browser, and tell me the exact link."

    /// One click instead of asking Claude yourself. Only into an idle live Terminal session, never over half-typed text.
    func askPreview(_ sid: String) throws {
        guard let r = Running.shared.sessions()[sid], let tty = r["tty"] as? String, Terminal.ttyRe.test(tty) else {
            throw ClutchError("This session isn’t open in a Terminal window. Continue it first, then try again.")
        }
        if (r["status"] as? String) != "idle" || LiveState.shared.attention[sid] != nil { throw ClutchError("Claude is busy or waiting on you in that window. Try again when it’s done.") }
        let screen = (try? Terminal.osa(Terminal.readTab, [tty])) ?? ""
        let boxRe = re("^\\s*[❯>]\\s?")
        let box = screen.components(separatedBy: "\n").suffix(15).filter { boxRe.test($0) }
        let typed = box.last.map { boxRe.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: "").trimmingCharacters(in: .whitespaces) } ?? ""
        if !typed.isEmpty && !typed.hasPrefix("Try \"") { throw ClutchError("You have something typed in that window already. Send or clear it first.") }
        try Terminal.osa(Terminal.typeInTab, [tty, Live.askPreviewText])
    }

    // MARK: restore after a restart

    struct PlanRow: Identifiable {
        var id: String { tty }
        let tty: String, window: String, folder: String?, how: String?, restoredAt: String?
        var sid: String?, leftAlone: Bool, candidates: [String], question: Bool, questionAuto: Bool
    }
    /// fresh: false uses what the background check already found (instant); true re-reads every window first.
    func restorePlan(fresh: Bool = true) -> [PlanRow] {
        if fresh || !homesChecked { findHomes(force: true) }
        let alone = leftAlone, att = LiveState.shared.attention
        // Newest last message first; windows with no matched session go last; left-alone windows at the very end.
        let last: (String?) -> String = { $0.flatMap { Index.shared[$0]?.meta["updated"] as? String } ?? "" }
        return homeTabs.filter { $0.claude || $0.sid != nil }.map { t in
            let a = t.sid.flatMap { att[$0] }
            let q = a != nil && (a?["tty"] as? String) == t.tty
            return PlanRow(tty: t.tty, window: t.window, folder: t.folder, how: t.how, restoredAt: t.restoredAt, sid: t.sid, leftAlone: alone.contains(t.key),
                           candidates: t.candidates.filter { Index.shared[$0] != nil }, question: q, questionAuto: q && (a?["remembered"] as? Bool) == true)
        }.sorted { a, b in
            if a.leftAlone != b.leftAlone { return !a.leftAlone }
            return last(a.sid) > last(b.sid)
        }
    }

    /// Restore windows, one after another. Checks every window in one quick read (no full re-scan), then reports
    /// what really happened to each: started, a startup question waiting, or why not.
    enum RestoreOutcome { case started, question(String), failed(String) }
    func restore(_ picks: [(tty: String, sid: String)], progress: @escaping (String, RestoreOutcome) -> Void) throws -> (count: Int, skipped: [String]) {
        let tabs = (try? Terminal.busyTabs()) ?? [:]
        let run = Running.shared.sessions()
        var jobs: [(String, String)] = [], problems: [String] = []
        for p in picks {
            let problem: String? =
                !Terminal.ttyRe.test(p.tty) || (!tabs.isEmpty && tabs[p.tty] == nil) ? "That window was closed."
                : tabs[p.tty] == true ? "Something is already running in that window. If Claude just started there, it’s restored."
                : Index.shared[p.sid] == nil ? "That session couldn’t be found."
                : run[p.sid] != nil ? "“\(title(p.sid).prefixChars(60))” is already live in another window. Use Go to window instead."
                : nil
            if let problem { problems.append(problem); progress(p.tty, .failed(problem)) } else { jobs.append((p.tty, p.sid)) }
        }
        if Set(jobs.map { $0.1 }).count != jobs.count { throw ClutchError("The same session is picked for two windows.") }
        if jobs.isEmpty { throw ClutchError(problems.first ?? "Nothing to restore.") }
        DispatchQueue.global().async {
            for (tty, sid) in jobs {
                do { _ = try self.openInTerminal(sid, tty: tty); progress(tty, .started) }
                catch let q as ShellQuestion { progress(tty, .question(q.localizedDescription)) }
                catch { progress(tty, .failed(error.localizedDescription)) }
            }
        }
        return (jobs.count, problems)
    }

    func setLeftAlone(_ ttys: [String], undo: Bool) {
        let byTty = Dictionary(homeTabs.map { ($0.tty, $0) }, uniquingKeysWith: { a, _ in a })
        let keys = ttys.compactMap { byTty[$0]?.key }
        let live = Set(byTty.values.map { $0.key })
        Store.shared.updateSettings { st in
            let cur = ((st["leftAlone"] as? [String]) ?? []).filter { live.contains($0) }
            if undo { st["leftAlone"] = cur.filter { !keys.contains($0) } }
            else { var seen = Set<String>(); st["leftAlone"] = Array((cur + keys).filter { seen.insert($0).inserted }.suffix(200)) }
        }
        Store.shared.save()
    }

    func showTab(_ tty: String) throws {
        guard Terminal.ttyRe.test(tty), homeTabs.contains(where: { $0.tty == tty }) else { throw ClutchError("That window isn't open anymore.") }
        if try Terminal.osa(Terminal.focusTab, [tty]) != "ok" { throw ClutchError("That window isn't open anymore.") }
        front(tty)
    }

    /// Bring any Terminal tab to the front by its tty (e.g. a window that was just restored).
    func bringForward(tty: String) throws {
        guard Terminal.ttyRe.test(tty) else { throw ClutchError("That window isn’t open anymore.") }
        try Terminal.osa(Terminal.bringTabs, [tty])
        front(tty)
    }

    /// Close a reopened window the person doesn't need. A copy of its text is kept first (last 30).
    func closeWindow(_ tty: String) throws {
        guard Terminal.ttyRe.test(tty), let t = restorable().first(where: { $0.tty == tty }) else {
            throw ClutchError("That window isn’t one Clutch Lab can close. Close it in Terminal instead.")
        }
        let text = (try? Terminal.osa(Terminal.historyTab, [tty])) ?? ""
        if text.isEmpty || text == "notfound" { throw ClutchError("That window isn’t open anymore.") }
        let cid = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))
        try? FileManager.default.createDirectory(at: Paths.closed, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = Paths.closed.appendingPathComponent("\(cid).txt")
        try? text.write(to: file, atomically: true, encoding: .utf8); chmod(file.path, 0o600)
        let res = try Terminal.osa(Terminal.closeWindow, [tty])
        if res != "ok" {
            try? FileManager.default.removeItem(at: file)
            throw ClutchError(res == "tabs" ? "That window has other tabs, so Clutch Lab won’t close it. Use Show window and close just that tab."
                              : res == "busy" ? "Something is running in that window, so Clutch Lab won’t close it. Use Show window to check it first." : "Couldn’t close that window.")
        }
        let tail = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let entry: JSON = ["id": cid, "at": now(), "window": t.window, "folder": t.folder ?? "", "sid": t.sid ?? NSNull(), "preview": (tail.last ?? "").prefixChars(120)]
        var closed = [entry] + ((Store.shared.get("_closed") as? [JSON]) ?? [])
        for old in closed.dropFirst(30) { if let id = old["id"] as? String { try? FileManager.default.removeItem(at: Paths.closed.appendingPathComponent("\(id).txt")) } }
        closed = Array(closed.prefix(30))
        Store.shared.set("_closed", closed); Store.shared.save()
        forgetTab(tty)
        DispatchQueue.global().async { self.findHomes(force: true) }
    }
    var closed: [JSON] { (Store.shared.get("_closed") as? [JSON]) ?? [] }
    func closedText(_ id: String) -> String? {
        guard id.range(of: "^[0-9a-f]{16}$", options: .regularExpression) != nil else { return nil }
        return try? String(contentsOf: Paths.closed.appendingPathComponent("\(id).txt"), encoding: .utf8)
    }

    // MARK: Focus (these sessions in front, every other Terminal window minimized)

    var focusSessions: [String] { ((Store.shared.get("_focus") as? JSON)?["sessions"] as? [String]) ?? [] }
    var focusMinimized: [String] { ((Store.shared.get("_focus") as? JSON)?["minimized"] as? [Any] ?? []).map { "\($0)" }.filter { Int($0) != nil } }
    private let focusLock = NSLock()
    private func saveFocus(_ sessions: [String], _ minimized: [String]) {
        Store.shared.set("_focus", ["sessions": sessions, "minimized": minimized])
        Store.shared.save()
    }

    /// The Terminal tab a session is in: where it's running, or the window it used to live in.
    func sessionTty(_ sid: String) -> String? {
        if let r = Running.shared.sessions()[sid] { return (r["where"] as? String) == "terminal" ? r["tty"] as? String : nil }
        return LiveState.shared.homes[sid]
    }
    /// Sessions in this project (or everything inside this folder) that have a Terminal tab open.
    func openSessions(in path: String) -> [String] {
        let inside = (try? scope(path))?.inside ?? false
        let match: (String) -> Bool = inside ? { $0 == path || $0.hasPrefix(path + "/") } : { $0 == path }
        var ids = Set<String>()
        for (sid, _) in Running.shared.sessions() where sessionTty(sid) != nil { if let s = Index.shared[sid], match(s.cwd) { ids.insert(sid) } }
        for (sid, _) in LiveState.shared.homes { if let s = Index.shared[sid], match(s.cwd) { ids.insert(sid) } }
        return Array(ids)
    }

    /// Is this path a project (exact folder) or a folder group (everything inside it)?
    func scope(_ path: String) throws -> (inside: Bool, label: String) {
        let known = Index.shared.cwds
        if known.contains(path) { return (false, Names.project(path)) }
        if Names.groupSkip().contains(path) || !known.contains(where: { $0.hasPrefix(path + "/") }) { throw ClutchError("Unknown project.") }
        return (true, Names.folder(path))
    }

    struct FocusResult { var count = 0; var hidden = 0 }

    /// Focus: bring these sessions' windows forward right away, then minimize every other window in the
    /// background (you're already looking at your session while the rest slide away). Replaces what's in focus, unless adding.
    func focus(_ sids: [String], add: Bool = false) throws -> FocusResult {
        let ttys = sids.compactMap { sessionTty($0) }
        if ttys.isEmpty { throw ClutchError("That session isn’t open in a Terminal window right now.") }
        try Terminal.osa(Terminal.bringTabs, ttys)
        front(ttys.first)
        var m = LiveState.shared.minimized; m.subtract(ttys); LiveState.shared.minimized = m
        focusLock.lock()
        // Focus means "only this": it replaces what was in focus. Adding (⌥-click) keeps the rest.
        var set = add ? focusSessions : []; for id in sids where !set.contains(id) { set.append(id) }
        saveFocus(set, focusMinimized)
        focusLock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { self.minimizeOthers() }
        return FocusResult(count: ttys.count)
    }

    /// Everything not in focus gets minimized (remembered, so Show all windows can bring it back).
    private func minimizeOthers() {
        focusLock.lock(); defer { focusLock.unlock() }
        let keep = Set(focusSessions.compactMap { sessionTty($0) })
        guard !keep.isEmpty, let wins = try? Terminal.windows() else { return }
        let others = wins.filter { !$0.mini && keep.isDisjoint(with: $0.ttys) }.map { $0.id }
        if !others.isEmpty { _ = try? Terminal.osa(Terminal.setMinimized, ["1"] + others) }
        var seen = Set<String>()
        let own = Set(wins.filter { !keep.isDisjoint(with: $0.ttys) }.map { $0.id })
        saveFocus(focusSessions, (focusMinimized.filter { !own.contains($0) } + others).filter { seen.insert($0).inserted })
        refreshWindowTabs()
    }

    /// Take sessions out of focus. Their window is minimized unless another focused session shares it.
    func unfocus(_ sids: [String]) throws -> FocusResult {
        focusLock.lock(); defer { focusLock.unlock() }
        let rest = focusSessions.filter { !sids.contains($0) }
        let still = Set(rest.compactMap { sessionTty($0) })
        let mine = Set(sids.compactMap { sessionTty($0) })
        // Only these sessions' windows get minimized; nothing else reappears (that's what Show all windows is for).
        var ids: [String] = []
        if !mine.isEmpty, let wins = try? Terminal.windows() {
            ids = wins.filter { !$0.mini && !mine.isDisjoint(with: $0.ttys) && still.isDisjoint(with: $0.ttys) }.map { $0.id }
            if !ids.isEmpty { try Terminal.osa(Terminal.setMinimized, ["1"] + ids) }
        }
        var seen = Set<String>()
        saveFocus(rest, (focusMinimized + ids).filter { seen.insert($0).inserted })
        refreshWindowTabs()
        return FocusResult(count: ids.count, hidden: ids.count)
    }

    func showAllWindows() throws -> FocusResult {
        focusLock.lock(); defer { focusLock.unlock() }
        let ids = focusMinimized
        if !ids.isEmpty { try Terminal.osa(Terminal.setMinimized, ["0"] + ids) }
        saveFocus([], []); refreshWindowTabs(); return FocusResult(count: ids.count)
    }

    func minimize(project path: String) throws -> FocusResult {
        let mine = Set(openSessions(in: path).compactMap { sessionTty($0) })
        if mine.isEmpty { throw ClutchError("None of this project’s sessions are open in a Terminal window right now.") }
        let ids = try Terminal.windows().filter { !$0.mini && !mine.isDisjoint(with: $0.ttys) }.map { $0.id }
        if !ids.isEmpty { try Terminal.osa(Terminal.setMinimized, ["1"] + ids) }
        refreshWindowTabs()
        return FocusResult(count: ids.count)
    }

    /// Which tabs share a window, for "Tab 2 of 2" on cards. Cheap: one list of windows and their tabs.
    func refreshWindowTabs() {
        guard Terminal.isRunning, let wins = try? Terminal.windows() else { LiveState.shared.windows = []; LiveState.shared.minimized = []; return }
        LiveState.shared.windows = wins.map { $0.ttys }
        LiveState.shared.minimized = Set(wins.filter { $0.mini }.flatMap { $0.ttys })
        // Focus ends by itself once you've brought its windows back some other way (e.g. in Terminal),
        // so cards don't keep saying "In focus" when nothing is.
        focusLock.lock()
        let stillMini = Set(wins.filter { $0.mini }.map { $0.id })
        let mini = focusMinimized.filter { stillMini.contains($0) }
        let openTtys = Set(wins.flatMap { $0.ttys })
        let sessions = focusSessions.filter { sessionTty($0).map(openTtys.contains) ?? false }
        if mini.isEmpty && !focusSessions.isEmpty { saveFocus([], []) }
        else if mini != focusMinimized || sessions != focusSessions { saveFocus(sessions, mini) }
        focusLock.unlock()
    }

    /// Set by the app: hand the front of the screen to Terminal (macOS ignores Terminal asking for it itself).
    var onFront: (() -> Void)?
    /// Hand the screen to Terminal. When Terminal becomes the active app, macOS brings forward the window you
    /// last typed in, which can land on top of the one we just raised; so raise ours once more right after.
    func front(_ tty: String? = nil) {
        onFront?()
        guard let tty, Terminal.ttyRe.test(tty) else { return }
        for delay in [0.25, 0.6] {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { _ = try? Terminal.osa(Terminal.raiseTab, [tty]) }
        }
    }

    // MARK: background workers

    func start() {
        // Matching idle Terminal tabs to sessions changes rarely; "needs you" should feel instant while you're looking.
        Thread.detachNewThread { while true { self.findHomes(force: true); Pace.wait(30, 180) } }
        Thread.detachNewThread { while true { self.scanAttention(); Pace.wait(5, 30) } }
        Thread.detachNewThread { SummaryWorker.shared.loop() }
    }
}

// MARK: - Catch me up (short summaries written by the person's own Claude Code, on this Mac)

final class SummaryWorker {
    static let shared = SummaryWorker()
    private let lock = NSLock()
    private var priority: [String] = []
    private var failures = 0, until = 0.0
    static let system = "You write very short 'catch me up' notes for a busy professional returning to an AI work session right before a meeting. Use plain everyday language and skip technical jargon unless it is the subject. Reply with JSON only, no prose: {\"about\": \"...\", \"left_off\": \"...\", \"next\": \"...\"}. Each value is one sentence of at most 18 words. about = what the session is for. left_off = the most recent state or result. next = the most likely next step, or \"Nothing pending\" if it looks finished."

    var enabled: Bool { (Store.shared.settings["catchMeUp"] as? Bool) ?? true }

    static var claudeBin: String? {
        let h = Paths.home.path
        return ["\(h)/.local/bin/claude", "/usr/local/bin/claude", "/opt/homebrew/bin/claude", "\(h)/.claude/local/claude"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func request(_ sid: String, force: Bool = false) {
        if force, var e = Summaries.shared.entry(sid) { e.removeValue(forKey: "errorAt"); e["n"] = -999; Summaries.shared.set(sid, e) }
        lock.lock(); priority.removeAll { $0 == sid }; priority.insert(sid, at: 0); lock.unlock()
    }

    private func prompt(_ s: Session) -> String {
        let st = (Store.shared.get(s.id) as? JSON) ?? [:]
        let title = nonEmpty(st["name"] as? String) ?? nonEmpty(s.meta["customTitle"] as? String) ?? (s.meta["aiTitle"] as? String) ?? ""
        var parts = ["Session title: \(title)", "Project folder: \(Names.project(s.cwd))"]
        if let fp = nonEmpty(s.meta["firstPrompt"] as? String) { parts.append("How it started (user): \(fp.prefixChars(600))") }
        var tail: [String] = [], budget = 6500
        for x in s.messages.reversed() where (x["role"] as? String) != "summary" {
            let line = "\((x["role"] as? String) == "user" ? "User" : "Claude"): \((x["text"] as? String ?? "").prefixChars(900))"
            if budget - line.count < 0 { break }
            tail.append(line); budget -= line.count
        }
        parts.append("Most recent part of the conversation:\n" + tail.reversed().joined(separator: "\n\n"))
        return parts.joined(separator: "\n\n")
    }

    private func summarize(_ s: Session) {
        guard let bin = SummaryWorker.claudeBin else { return }
        var entry: JSON
        let r = run(bin, ["-p", "--model", "haiku", "--no-session-persistence", "--tools", "", "--system-prompt", SummaryWorker.system, "--output-format", "text"],
                    timeout: 90, stdin: Data(prompt(s).utf8), cwd: Paths.data.path)
        if r.code == 0, let m = re("\\{.*\\}", .dotMatchesLineSeparators).first(r.out), let js = r.out.group(m, 0),
           let d = try? JSONSerialization.jsonObject(with: Data(js.utf8)) as? JSON {
            entry = [:]
            for k in ["about", "left_off", "next"] { entry[k] = "\(d[k] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines).prefixChars(300) }
            entry["n"] = s.messages.count; entry["at"] = now(); failures = 0
        } else {
            failures += 1
            if failures >= 3 { until = now() + 900 }   // signed out / offline: back off instead of hammering
            entry = Summaries.shared.entry(s.id) ?? [:]
            entry["error"] = (r.err.isEmpty ? r.out : r.err).trimmingCharacters(in: .whitespacesAndNewlines).prefixChars(200)
            entry["errorAt"] = now()
        }
        Summaries.shared.set(s.id, entry)
    }

    func loop() {
        while true {
            if !enabled || now() < until || SummaryWorker.claudeBin == nil { sleepSeconds(30); continue }
            var pick: Session?
            lock.lock()
            while pick == nil, !priority.isEmpty { let c = priority.removeFirst(); if let s = Index.shared[c], Summaries.shared.needs(s) { pick = s } }
            lock.unlock()
            if pick == nil {
                let run = Running.shared.sessions()
                pick = Index.shared.all.sorted { ($0.meta["updated"] as? String ?? "") > ($1.meta["updated"] as? String ?? "") }
                    .first { (run[$0.id]?["status"] as? String) != "busy" && Summaries.shared.needs($0) }
            }
            if let s = pick { summarize(s) } else { sleepSeconds(10) }
        }
    }
}

// MARK: - Your activity (counts only, computed on this Mac)

struct ActivityDay { var n = 0, terminal = 0, desktop = 0; var sessions = Set<String>() }

struct ActivityData {
    var today: Date
    var days: [String: ActivityDay]
    var hours: [Int], weekdays: [Int]           // weekdays: Monday = 0
    var hoursToday: [Int], hoursYesterday: [Int]
    var streak: Int
    var ships: [String: Int]                    // day -> pushes
    var retentionDays: Int, retentionBy: String
    var projectName: String?
    var projectDays: [String: [String: Int]] = [:]    // project folder -> day -> prompts
    var shipRoots: [String: [String: Int]] = [:]      // day -> repo root -> pushes
    /// Pushes on a given day that belong to a project (its repo, or a repo it lives inside).
    /// Each repo's pushes count once: for the project at the repo's own folder if there is one,
    /// otherwise for the project folder that contains it (or that it contains).
    func ships(day: String, cwd: String, projects: Set<String>) -> Int {
        (shipRoots[day] ?? [:]).filter { root, _ in
            if root == cwd || root.hasPrefix(cwd + "/") { return true }
            return cwd.hasPrefix(root + "/") && !projects.contains(root)
                && !projects.contains { $0 != cwd && cwd.hasPrefix($0 + "/") && $0.hasPrefix(root) }
        }.values.reduce(0, +)
    }
}

enum Activity {
    static let dayFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    static func key(_ d: Date) -> String { dayFmt.string(from: d) }

    static func retention() -> (Int, String) {
        let sources = [("organization", URL(fileURLWithPath: "/Library/Application Support/ClaudeCode/managed-settings.json")),
                       ("you", Paths.home.appendingPathComponent(".claude/settings.json"))]
        for (who, url) in sources {
            if let d = readJSON(url) as? JSON, let v = d["cleanupPeriodDays"] as? Double, v >= 0 { return (Int(v), who) }
        }
        return (30, "default")
    }

    private static let shipsLock = NSLock()
    private static var shipsAt = 0.0, shipsData: [String: [String: Int]] = [:]   // day -> repo root -> pushes

    private static func git(_ repo: String, _ args: [String]) -> String {
        let r = run("/usr/bin/git", ["-C", repo] + args, timeout: 5, env: ["GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0"])
        return r.code == 0 ? r.out : ""
    }

    /// Days you pushed to GitHub (or any remote), from each project's own local record. Never contacts GitHub.
    static func gitShips() -> [String: [String: Int]] {
        shipsLock.lock(); defer { shipsLock.unlock() }
        if !Gate.folders { return [:] }
        if now() - shipsAt < 600 { return shipsData }
        if Index.shared.cwds.isEmpty { return [:] }   // still finding projects: don't remember an empty answer
        var roots = Set<String>()
        for cwd in Index.shared.cwds where FileManager.default.fileExists(atPath: cwd) {
            let root = git(cwd, ["rev-parse", "--show-toplevel"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !root.isEmpty && root != Paths.home.path { roots.insert(root) }
        }
        var days: [String: [String: Int]] = [:]
        let rx = re("@\\{(\\d+)\\}\\t(.*)$")
        for root in roots {
            var stamps = Set<Int>()
            for ref in git(root, ["for-each-ref", "--format=%(refname)", "refs/remotes"]).split(whereSeparator: \.isWhitespace).prefix(30) {
                for ln in git(root, ["reflog", "show", "--date=unix", "--format=%gd%x09%gs", String(ref)]).components(separatedBy: "\n") {
                    if let m = rx.first(ln), let t = ln.group(m, 1).flatMap(Int.init), (ln.group(m, 2) ?? "").contains("update by push") { stamps.insert(t) }
                }
            }
            for t in stamps { days[key(Date(timeIntervalSince1970: Double(t))), default: [:]][root, default: 0] += 1 }
        }
        shipsData = days; shipsAt = now()
        return days
    }

    /// scope: (path, inside) to count one project, or everything inside a folder group.
    static func summary(scope: (String, Bool)? = nil) -> ActivityData {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date()), yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        func inScope(_ cwd: String) -> Bool { guard let (p, inside) = scope else { return true }; return cwd == p || (inside && cwd.hasPrefix(p + "/")) }
        var days: [String: ActivityDay] = [:], hours = Array(repeating: 0, count: 24), weekdays = Array(repeating: 0, count: 7)
        var hT = Array(repeating: 0, count: 24), hY = Array(repeating: 0, count: 24)
        var projectDays: [String: [String: Int]] = [:]
        // Automated runs (a schedule or script) aren't you working: they stay out of your stats and cards.
        for s in Index.shared.all where inScope(s.cwd) && (s.meta["source"] as? String) != "auto" {
            let src = (s.meta["source"] as? String) == "desktop" ? "desktop" : "terminal"
            for m in s.messages where (m["role"] as? String) == "user" {
                guard let dt = Search.date(m["ts"]) else { continue }
                let d = cal.startOfDay(for: dt)
                if d > today { continue }
                let h = cal.component(.hour, from: dt)
                if d == today { hT[h] += 1 } else if d == yesterday { hY[h] += 1 }
                let k = key(dt)
                var r = days[k] ?? ActivityDay()
                r.n += 1; if src == "desktop" { r.desktop += 1 } else { r.terminal += 1 }
                r.sessions.insert(s.id); days[k] = r
                projectDays[s.cwd, default: [:]][k, default: 0] += 1
                hours[h] += 1
                weekdays[(cal.component(.weekday, from: dt) + 5) % 7] += 1
            }
        }
        var streak = 0, d = today
        if days[key(d)] == nil { d = yesterday }
        while days[key(d)] != nil { streak += 1; d = cal.date(byAdding: .day, value: -1, to: d)! }
        var ships: [String: Int] = [:]
        let todayKey = key(today)
        let allShips = gitShips()
        for (k, roots) in allShips where k <= todayKey {
            let n: Int
            if let (p, inside) = scope { n = roots.filter { $0.key == p || p.hasPrefix($0.key + "/") || (inside && $0.key.hasPrefix(p + "/")) }.values.reduce(0, +) }
            else { n = roots.values.reduce(0, +) }
            if n > 0 { ships[k] = n }
        }
        let (rd, rb) = retention()
        return ActivityData(today: today, days: days, hours: hours, weekdays: weekdays, hoursToday: hT, hoursYesterday: hY, streak: streak,
                            ships: ships, retentionDays: rd, retentionBy: rb,
                            projectName: scope.map { $0.1 ? Names.folder($0.0) : Names.project($0.0) },
                            projectDays: projectDays, shipRoots: allShips)
    }
}

// MARK: - Emoji search for the project icon picker (from the system's own Unicode names)

enum EmojiList {
    static let aliases: [String: String] = [
        "🚗": "car auto drive", "💰": "money cash budget finance", "💵": "money cash dollar", "🎵": "music song",
        "🎧": "music audio podcast", "🎶": "music", "❤️": "love heart", "🏠": "home house", "💼": "work job business",
        "💡": "idea", "🧠": "brain think smart", "📈": "growth chart stocks up", "📉": "down chart stocks",
        "🍔": "food burger", "🍕": "food pizza", "☕": "coffee", "✈️": "travel flight plane trip", "🏋️": "gym fitness workout",
        "🛍️": "shopping store", "📚": "books study school read", "🎓": "school graduate education", "🧾": "receipt invoice taxes",
        "⚖️": "legal law dispute", "🤖": "robot ai bot", "✨": "magic sparkle new", "🚀": "launch startup rocket",
        "🎨": "art design", "📸": "photo camera", "🎬": "video film movie", "✍️": "write writing journal", "📝": "notes write memo",
        "🗓️": "calendar schedule", "📅": "calendar date", "🔧": "fix tool", "🛠️": "build tools", "🐛": "bug", "🧪": "test experiment",
        "📊": "data dashboard report", "🎮": "game gaming play", "🏆": "win trophy goal", "🎯": "goal target focus",
        "👶": "baby kid", "🐶": "dog pet", "🐱": "cat pet", "🌱": "plant grow garden", "🏥": "health hospital", "💊": "health medicine",
    ]
    static let all: [(String, String)] = {
        var out: [(String, String)] = [], seen = Set<String>()
        func add(_ ch: String) {
            let base = ch.replacingOccurrences(of: "\u{FE0F}", with: "")
            guard let sc = base.unicodeScalars.first, !seen.contains(base), let name = sc.properties.name?.lowercased() else { return }
            seen.insert(base)
            out.append((ch, (name + " " + (aliases[ch] ?? "")).trimmingCharacters(in: .whitespaces)))
        }
        for (lo, hi) in [(0x1F600, 0x1F650), (0x1F300, 0x1F3FB), (0x1F400, 0x1F4FF), (0x1F680, 0x1F6D8), (0x1F90C, 0x1FA00), (0x1FA70, 0x1FB00)] {
            for c in lo..<hi { if let u = Unicode.Scalar(c), u.properties.isEmojiPresentation { add(String(Character(u))) } }
        }
        for ch in "☀️☁️☂️☕⚡⚽⚾⛄⛅⛪⛰️⛵⛺⛽✂️✅✈️✉️✊✋✌️✍️✏️✒️✔️✨❄️❌❓❗❤️➕➖⭐⭕⌛⏰⏳☎️♻️⚖️⚙️⚠️⚓☘️♟️☯️" { add(String(ch)) }
        for ch in aliases.keys { add(ch) }
        return out
    }()
    static func search(_ q: String) -> [String] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        var scored: [(Int, String)] = []
        for (ch, name) in all {
            let nw = name.split(separator: " ").map(String.init)
            var sc = 0
            for w in words {
                let exact = nw.contains(w), pre = nw.contains { $0.hasPrefix(w) }
                if !exact && !pre { sc = 0; break }
                sc += exact ? 3 : 1
            }
            if sc > 0 { scored.append((sc, ch)) }
        }
        return scored.sorted { $0.0 > $1.0 }.prefix(40).map { $0.1 }
    }
}
