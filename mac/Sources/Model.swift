import SwiftUI
import AppKit

// MARK: - What the interface shows for each session (built from the engine's view, Views.session)

struct Hit: Equatable, Hashable { let role: String, text: String }
struct LocalURL: Equatable, Hashable { let url: String, port: Int, state: String, by: String
    var host: String { url.replacingOccurrences(of: "^https?://", with: "", options: .regularExpression) } }
struct ArtifactLink: Equatable, Hashable { let url: String, title: String, desc: String, versions: Int }
struct Attention: Equatable { let kind: String, text: String, tty: String?, label: String?, options: [String], risky: Bool, remembered: Bool }

struct SessionItem: Identifiable, Equatable {
    /// Its reopened window is just asking a shell startup question (not Claude): Restore handles that, so it isn't "needs you".
    var shellAtHome: Bool { hasHome && !running && attention?.kind == "shell" }
    var needsYou: Bool { attention != nil && !shellAtHome }
    /// Started by a schedule or script (claude -p, the Agent SDK), not by you.
    var automated: Bool { source == "auto" }
    let id: String, title: String, autoTitle: String, project: String, folder: String, cwd: String, source: String
    let updated: Date?, started: Date?, userTurns: Int, favorite: Bool, note: String, branch: String?, cost: Double?
    let handle: String?
    let running: Bool, working: Bool, runningIn: String?, canFocus: Bool, cwdExists: Bool
    var hasHome: Bool                                    // its old window came back after a restart (cleared at once when closed)
    let activityVerb: String?, activityElapsed: String?
    let summaryAbout: String?, summaryLeftOff: String?, summaryNext: String?, summaryAt: Double?, summaryState: String
    let hits: [Hit], urls: [LocalURL], artifacts: [ArtifactLink], webProject: Bool, attention: Attention?
    let tab: Int?, tabs: Int?, tabMates: [String]       // shares its Terminal window with other tabs
    let minimized: Bool                                 // its Terminal window is minimized
    let liveSince: Date?                                // when Claude started running in it (or last changed status)

    init(_ v: JSON) {
        id = v["id"] as? String ?? ""
        title = v["title"] as? String ?? "Untitled session"
        autoTitle = v["autoTitle"] as? String ?? ""
        project = v["project"] as? String ?? ""
        folder = v["folder"] as? String ?? ""
        cwd = v["cwd"] as? String ?? ""
        source = v["source"] as? String ?? "terminal"
        updated = Search.date(v["updated"]); started = Search.date(v["started"])
        userTurns = v["userTurns"] as? Int ?? 0
        favorite = v["favorite"] as? Bool ?? false
        note = v["note"] as? String ?? ""
        branch = v["branch"] as? String
        cost = v["cost"] as? Double
        running = v["running"] as? Bool ?? false
        working = v["working"] as? Bool ?? false
        runningIn = v["runningIn"] as? String
        handle = (v["handle"] as? String).flatMap(nonEmpty).map { "@" + $0 }
        canFocus = v["canFocus"] as? Bool ?? false
        hasHome = v["hasHome"] as? Bool ?? false
        cwdExists = v["cwdExists"] as? Bool ?? true
        let act = v["activity"] as? JSON
        activityVerb = nonEmpty(act?["verb"] as? String); activityElapsed = nonEmpty(act?["elapsed"] as? String)
        let s = v["summary"] as? JSON
        summaryAbout = s?["about"] as? String; summaryLeftOff = s?["left_off"] as? String; summaryNext = s?["next"] as? String
        summaryAt = s?["at"] as? Double
        summaryState = v["summaryState"] as? String ?? "pending"
        hits = ((v["hits"] as? [JSON]) ?? []).compactMap { h in (h["text"] as? String).map { Hit(role: h["role"] as? String ?? "", text: $0) } }
        urls = ((v["urls"] as? [JSON]) ?? []).map { LocalURL(url: $0["url"] as? String ?? "", port: $0["port"] as? Int ?? 0, state: $0["state"] as? String ?? "off", by: $0["by"] as? String ?? "") }
        artifacts = ((v["artifacts"] as? [JSON]) ?? []).map { ArtifactLink(url: $0["url"] as? String ?? "", title: $0["title"] as? String ?? "", desc: $0["desc"] as? String ?? "", versions: $0["versions"] as? Int ?? 1) }
        webProject = v["webProject"] as? Bool ?? false
        tab = v["tab"] as? Int; tabs = v["tabs"] as? Int; tabMates = v["tabMates"] as? [String] ?? []
        minimized = v["minimized"] as? Bool ?? false
        liveSince = (v["liveSince"] as? Double).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        if let a = v["attention"] as? JSON {
            attention = Attention(kind: a["kind"] as? String ?? "claude", text: a["text"] as? String ?? "", tty: a["tty"] as? String, label: a["label"] as? String,
                                  options: a["options"] as? [String] ?? [], risky: a["risky"] as? Bool ?? false, remembered: a["remembered"] as? Bool ?? false)
        } else { attention = nil }
    }
    var workVerb: String { (activityVerb ?? "Working") + "…" }
}

enum SidebarItem: Hashable {
    case all, attention, favorites, live, terminal, desktop, automated, activity
    case project(String), group(String)
    var key: String {
        switch self {
        case .all: return "all"; case .attention: return "attn"; case .favorites: return "fav"; case .live: return "live"
        case .terminal: return "terminal"; case .desktop: return "desktop"; case .automated: return "auto"; case .activity: return "activity"
        case .project(let p): return "p:" + p; case .group(let g): return "g:" + g
        }
    }
    static func from(_ k: String) -> SidebarItem {
        switch k {
        case "attn": return .attention; case "fav": return .favorites; case "live": return .live; case "terminal": return .terminal
        case "desktop": return .desktop; case "auto": return .automated; case "activity": return .activity
        default:
            if k.hasPrefix("p:") { return .project(String(k.dropFirst(2))) }
            if k.hasPrefix("g:") { return .group(String(k.dropFirst(2))) }
            return .all
        }
    }
}

/// One row in the sidebar's project tree.
struct TreeRow: Identifiable, Hashable {
    var id: String { (pinned ? "pin:" : "") + path }
    let path: String, name: String, group: Bool, depth: Int, count: Int, pinned: Bool
    let fold: String   // "", "open", "shut"
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var cwd: String? = nil
    var actions: [ToastAction] = []
    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}
struct ToastAction: Identifiable { let id = UUID(); let label: String; let run: () -> Void }

/// A message in the detail pane: a problem, a shell question, or an FYI.
struct DetailBox: Equatable {
    enum Kind: Equatable { case problem, question, info }
    let kind: Kind, title: String, message: String
    var question: String? = nil, tty: String? = nil, options: [String] = [], risky: Bool = false
    var copied = false
}

enum Sheet: Identifiable, Equatable {
    case settings, restore, help, editProject(String), closed(String, String), share(String?), welcome, primer
    var id: String {
        switch self {
        case .settings: return "settings"; case .restore: return "restore"; case .help: return "help"
        case .editProject(let c): return "edit:" + c; case .closed(let i, _): return "closed:" + i; case .share(let p): return "share:" + (p ?? ""); case .welcome: return "welcome"; case .primer: return "primer"
        }
    }
}

// MARK: - The app's state

@MainActor
final class AppModel: ObservableObject {
    @Published var all: [SessionItem] = []          // every session (sidebar counts, board)
    @Published var results: [SessionItem] = []      // search results while searching
    @Published var sidebar: SidebarItem = .all {
        didSet {
            UserDefaults.standard.set(sidebar.key, forKey: "view")
            if sidebar == .activity { loadActivity(force: true) }
            if let s = selection, sidebar != .activity, !visible.contains(where: { $0.id == s }) { selection = nil }
        }
    }
    @Published var selection: String? { didSet { if let s = selection, s != oldValue { messagesCache = loadMessages(s); box = nil; editingTitle = false; requestSummaryIfNeeded(s) } } }
    @Published var query = "" { didSet { if query != oldValue { if !query.isEmpty && sidebar != .all { sidebar = .all }; selection = nil; refreshSoon() } } }
    @Published var searchInfo: JSON = [:]
    @Published var loaded = false
    @Published var restorable = 0
    @Published var restorableIn: [String] = []        // project folder of each window to restore ("" if unknown)
    var restoreScope: String?                         // Review & restore opened from inside this project/folder
    /// The project or folder you're looking at, if any, and whether it means "everything inside it".
    var scope: (path: String, inside: Bool)? {
        switch sidebar { case .project(let p): return (p, false); case .group(let p): return (p, true); default: return nil }
    }
    func restorableCount(in path: String, inside: Bool) -> Int {
        restorableIn.filter { inside ? ($0 == path || $0.hasPrefix(path + "/")) : $0 == path }.count
    }
    func openRestore(scope: String?) { restoreScope = scope; sheet = .restore }

    // MARK: Restore all, straight from the banner (no popup), and automatic restore after a restart

    struct BulkRestore { let total: Int, unsure: Int; var started = 0, questions = 0, failed = 0
        var finished: Int { started + questions + failed }
        mutating func add(_ o: Live.RestoreOutcome) { switch o { case .started: started += 1; case .question: questions += 1; case .failed: failed += 1 } }
    }
    @Published var bulk: BulkRestore?
    /// Settings: bring every confidently matched window back as soon as Clutch Lab finds it after a restart.
    @Published var autoRestore = UserDefaults.standard.bool(forKey: "restore.auto") {
        didSet { UserDefaults.standard.set(autoRestore, forKey: "restore.auto") }
    }
    private var autoTried: Set<String> = []      // windows automatic restore already tried (never retried this launch)

    /// Restores every window matched by its conversation (in a project, if given). Guesses and windows you
    /// left alone wait for Review. Progress shows on the banner; one summary at the end.
    func restoreAllNow(scope: String? = nil, auto: Bool = false) {
        guard bulk == nil else { return }
        let tried = autoTried
        work.async {
            let plan = Live.shared.restorePlan(fresh: false)
            let rows = plan.filter { r in
                if r.leftAlone { return false }
                if auto && (tried.contains(r.tty) || r.restoredAt == nil) { return false }   // auto: only windows macOS reopened
                guard let p = scope else { return true }
                guard let cwd = r.sid.flatMap({ Index.shared[$0]?.cwd }) else { return false }
                return cwd == p || cwd.hasPrefix(p + "/")
            }
            var seen = Set<String>()
            let picks = rows.filter { $0.how == "sure" && $0.sid != nil && seen.insert($0.sid!).inserted }.map { (tty: $0.tty, sid: $0.sid!) }
            let unsure = rows.count - picks.count
            DispatchQueue.main.async {
                if auto { self.autoTried.formUnion(rows.map(\.tty)) }
                if picks.isEmpty { if !auto { self.openRestore(scope: scope) }; return }
                self.bulk = BulkRestore(total: picks.count, unsure: unsure)
                self.work.async {
                    do {
                        _ = try Live.shared.restore(picks) { tty, outcome in
                            DispatchQueue.main.async {
                                if case .started = outcome { self.forgetHome(picks.first { $0.tty == tty }?.sid) }
                                self.bulk?.add(outcome)
                                if let b = self.bulk, b.finished >= b.total { self.finishBulk(b, auto: auto) }
                            }
                        }
                    } catch {
                        DispatchQueue.main.async { self.bulk = nil; self.show(error.localizedDescription); self.updateRestorable() }
                    }
                }
            }
        }
    }
    private func finishBulk(_ b: BulkRestore, auto: Bool) {
        bulk = nil
        var parts = [(auto ? "Restored automatically: " : "") + "\(b.started) of \(b.total) back"]
        if b.questions > 0 { parts.append("\(b.questions) waiting on a question") }
        if b.failed > 0 { parts.append("\(b.failed) couldn’t be restored") }
        if b.unsure > 0 { parts.append("\(b.unsure) to check") }
        let review = b.questions + b.failed + b.unsure > 0
        refresh(); updateRestorable()
        // After a couple of manual Restore alls, offer to do it automatically (once).
        let d = UserDefaults.standard
        if !auto && !autoRestore && !d.bool(forKey: "restore.autoOffered") {
            let n = d.integer(forKey: "restore.allCount") + 1; d.set(n, forKey: "restore.allCount")
            if n >= 2 && !review {
                d.set(true, forKey: "restore.autoOffered")
                show(parts.joined(separator: " · ") + ". Do this automatically after every restart?", actions: [
                    ToastAction(label: "Turn on") { self.autoRestore = true; self.show("Turned on. Change it anytime in Settings → Windows from your restart") },
                    ToastAction(label: "Not now") {}
                ])
                return
            }
        }
        show(parts.joined(separator: " · "), actions: review ? [ToastAction(label: "Review") { self.openRestore(scope: nil) }] : [])
    }
    /// Called whenever the count of waiting windows changes: automatic restore, if it's on.
    func maybeAutoRestore() {
        guard autoRestore, restorable > 0, bulk == nil, sheet == nil else { return }
        restoreAllNow(auto: true)
    }
    /// Recount only the windows waiting to be restored (no full refresh), so the banner changes right away.
    /// Its old window was closed or restored: update the card now instead of after the next full refresh.
    func forgetHome(_ sid: String?) {
        guard let sid else { return }
        if let i = all.firstIndex(where: { $0.id == sid }) { all[i].hasHome = false }
        if let i = results.firstIndex(where: { $0.id == sid }) { results[i].hasHome = false }
    }
    func updateRestorable() {
        DispatchQueue.global(qos: .userInitiated).async {
            let n = Live.shared.restorableCount
            let alone = Live.shared.leftAlone
            let where_ = Live.shared.restorable().filter { !alone.contains($0.key) }.map { t in t.sid.flatMap { Index.shared[$0]?.cwd } ?? "" }
            DispatchQueue.main.async { self.restorable = n; self.restorableIn = where_; self.maybeAutoRestore() }
        }
    }
    @Published var focus: [FocusChip] = []
    @Published var focusHidden = 0
    @Published var toast: Toast?
    @Published var box: DetailBox?
    @Published var sheet: Sheet?
    @Published var resuming: String?
    @Published var activity: ActivityData?
    @Published var activityDay: String?
    @Published var editingTitle = false
    @Published var revision = 0                      // bumps when settings change
    @Published var folded: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "folded") ?? []) { didSet { UserDefaults.standard.set(Array(folded), forKey: "folded") } }
    @Published var appearance: String = UserDefaults.standard.string(forKey: "appearance") ?? "light" {
        didSet { UserDefaults.standard.set(appearance, forKey: "appearance"); applyAppearance() }
    }
    @Published var messagesCache: [JSON] = []
    @Published var loadProgress: (done: Int, total: Int)?   // first launch with no saved copies yet
    // "Getting ready" bar: shown until sessions are counted and Terminal windows checked, so an empty spot never
    // looks like "nothing there" when the app is still looking.
    @Published var firstPassDone = false
    @Published var terminalChecking = false
    @Published var terminalChecked = false
    @Published var terminalWindows = 0
    @Published var terminalProblem: String?
    @Published var justReady = false
    var terminalWatched: Bool { Gate.terminal && UserDefaults.standard.bool(forKey: "welcomed") }
    var ready: Bool { firstPassDone && loadProgress == nil && (!terminalWatched || terminalChecked) }
    private func syncTerminalStatus() {
        let wasReady = ready
        let l = Live.shared
        terminalChecking = l.homesChecking; terminalChecked = l.homesChecked
        terminalWindows = l.homesWindows; terminalProblem = l.homesProblem
        noteReady(wasReady)
    }
    private func noteReady(_ wasReady: Bool) {
        guard !wasReady, ready, !readyAnnounced else { return }
        readyAnnounced = true
        justReady = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.justReady = false }
    }
    private var readyAnnounced = false
    func recheckTerminal() {
        terminalProblem = nil; terminalChecking = true
        DispatchQueue.global(qos: .userInitiated).async { Live.shared.findHomes(force: true) }
    }

    struct FocusChip: Equatable { let id: String, label: String, cwd: String }   // a session in focus

    private var timer: Timer?
    private var pending: DispatchWorkItem?
    private var notesSince = Date().timeIntervalSince1970
    private var toastTimer: DispatchWorkItem?
    private var keyMonitor: Any?
    private var started = false
    private let work = DispatchQueue(label: "clutch.work", qos: .userInitiated)

    func applyAppearance() {
        switch appearance {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "system": NSApp.appearance = nil
        default: NSApp.appearance = NSAppearance(named: .aqua)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        applyAppearance()
        Paths.prepare()
        Live.shared.onFront = { DispatchQueue.main.async { AppModel.bringTerminalForward() } }
        Live.shared.onHomesChange = { [weak self] in DispatchQueue.main.async { self?.syncTerminalStatus(); self?.refreshSoon() } }
        Store.shared.load()
        Summaries.shared.load()
        // Every launch starts on All sessions, the home page (after a restart that's where Restore makes sense).
        if UserDefaults.standard.bool(forKey: "welcomed") {
            Live.shared.start()
        } else {
            // First run: nothing touches project folders or Terminal until the welcome explains why.
            Gate.folders = false; Gate.terminal = false
        }
        // Show the welcome once projects are found, so it can say where they live.
        refresh { if !UserDefaults.standard.bool(forKey: "welcomed") { self.sheet = .welcome } }
        // Refresh every 8 seconds while you're looking; every minute when no window or menu bar panel is showing
        // (twice as slow in Low Power Mode). Coming back to the app refreshes right away.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.paceTick() } }
        timer?.tolerance = 1
        installKeys()
    }

    // MARK: refresh

    var menuOpen = false { didSet { if menuOpen { paceTick() } } }
    private var lastRefreshAt = Date()

    /// Notice when someone changes how long Claude Code keeps history (e.g. pasting the command from Your activity),
    /// so the note updates by itself. Only the file's date is checked, so this is nearly free.
    private var settingsStamp: Date?, settingsStampRead = false
    func checkRetention() {
        let path = Paths.home.appendingPathComponent(".claude/settings.json").path
        let m = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        defer { settingsStamp = m; settingsStampRead = true }
        guard settingsStampRead, m != settingsStamp, var a = activity else { return }
        let (days, by) = Activity.retention()
        guard days != a.retentionDays || by != a.retentionBy else { return }
        a.retentionDays = days; a.retentionBy = by; activity = a
        show(days > 0 ? "Updated: Claude Code now keeps \(days) days of history" : "Updated: Claude Code now keeps history forever")
    }

    @MainActor func paceTick() {
        checkRetention()
        let wasVisible = Pace.visible
        Pace.visible = menuOpen || NSApp.windows.contains { $0.canBecomeMain && $0.isVisible && $0.occlusionState.contains(.visible) }
        let due = Date().timeIntervalSince(lastRefreshAt) >= Pace.every(8, 60)
        if due || (Pace.visible && !wasVisible) { refresh() }
    }

    func refreshSoon(_ delay: Double = 0.16) {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in Task { @MainActor in self?.refresh() } }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func refresh(force: Bool = false, then: (() -> Void)? = nil) {
        lastRefreshAt = Date()
        let q = query, since = notesSince, firstLoad = !loaded
        work.async {
            if firstLoad && Index.shared.quickLoad() > 0 {
                // Show the last saved copy of everything right away, then catch up below.
                let quick = Search.run("").0.map(SessionItem.init)
                DispatchQueue.main.async { if !self.loaded { self.all = quick; self.loaded = true } }
            }
            Index.shared.scan(force: force) { done, total in
                if firstLoad && total > 2 { DispatchQueue.main.async { self.loadProgress = done < total ? (done, total) : nil } }
            }
            Summaries.shared.load()
            if firstLoad { Search.warmIndex() }   // catch the search index up once, so the first search is instant
            let everything = Search.run("").0.map(SessionItem.init)
            var res: [SessionItem] = [], info: JSON = [:]
            if !q.isEmpty { let (r, i) = Search.run(q); res = r.map(SessionItem.init); info = i }
            let restorable = Live.shared.restorableCount
            let alone = Live.shared.leftAlone
            let restorableIn = Live.shared.restorable().filter { !alone.contains($0.key) }.map { t in t.sid.flatMap { Index.shared[$0]?.cwd } ?? "" }
            let focusIds = Live.shared.focusSessions
            let hidden = Live.shared.focusMinimized.count
            let notes = Live.shared.notes(since: since)
            DispatchQueue.main.async {
                if q == self.query { self.results = res; self.searchInfo = info }
                self.all = everything
                self.restorable = restorable
                self.restorableIn = restorableIn
                self.maybeAutoRestore()
                self.focus = focusIds.compactMap { id in everything.first { $0.id == id }.map { FocusChip(id: id, label: $0.title, cwd: $0.cwd) } }
                self.focusHidden = hidden
                let wasReady = self.ready
                self.loaded = true
                self.firstPassDone = true
                if firstLoad { self.loadProgress = nil }
                self.noteReady(wasReady)
                if self.activityWanted { self.loadActivity(force: true) }
                if let sel = self.selection { self.messagesCache = self.loadMessages(sel) }
                if let last = notes.last { self.notesSince = last.at }
                for (i, n) in notes.enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 3.5) { self.showNote(n) } }
                if !q.isEmpty && q == self.query && self.selection == nil, let first = res.first { self.selection = first.id }
                let attn = everything.filter { $0.needsYou }.count
                NSApp.dockTile.badgeLabel = attn > 0 ? "\(attn)" : nil
                then?()
            }
        }
    }

    private func showNote(_ n: LiveNote) {
        if let s = n.suggest {
            show(n.text, actions: [
                ToastAction(label: "For \(s.folder)") { self.background({ try Live.shared.addSuggestedRule(s.id, scope: "folder") }, done: "Remembered for \(s.folder)") },
                ToastAction(label: "Every session") { self.background({ try Live.shared.addSuggestedRule(s.id, scope: "all") }, done: "Remembered for every session") },
            ])
        } else if n.change { show(n.text, actions: [ToastAction(label: "Change") { self.sheet = .settings }]) }
        else { show(n.text) }
    }

    // MARK: welcome + just-in-time permission notes

    func finishWelcome(catchMeUp: Bool) {
        let first = !UserDefaults.standard.bool(forKey: "welcomed")
        UserDefaults.standard.set(true, forKey: "welcomed")
        setSetting("catchMeUp", catchMeUp)
        Gate.folders = true; Gate.terminal = true
        if first { Live.shared.start() }
        refresh()
    }

    /// Runs `action` once Terminal control is sorted. If macOS hasn't asked yet, a short note explains
    /// what's about to pop up first, so the system dialog never arrives out of nowhere.
    var pendingTerminalAction: (() -> Void)?
    func withTerminal(_ action: @escaping () -> Void) {
        work.async {
            let st = Permissions.terminal(ask: false)
            DispatchQueue.main.async {
                if st == .notAsked { self.pendingTerminalAction = action; self.sheet = .primer }
                else { action() }
            }
        }
    }
    func primerDone(allow: Bool) {
        let action = pendingTerminalAction
        pendingTerminalAction = nil
        sheet = nil
        guard allow, let action else { return }
        work.async {
            _ = Permissions.terminal(ask: true)
            DispatchQueue.main.async { action() }
        }
    }

    // MARK: lists

    var settings: JSON { _ = revision; return Store.shared.settings }

    func filtered(_ list: [SessionItem], _ v: SidebarItem) -> [SessionItem] {
        // Automated runs live under Automated only (they still count if one is live or needs you).
        let mine = list.filter { !$0.automated }
        switch v {
        case .all, .activity: return mine
        case .attention: return list.filter { $0.needsYou }
        case .favorites: return mine.filter(\.favorite)
        case .live: return list.filter(\.running)
        case .terminal: return mine.filter { $0.source == "terminal" }
        case .desktop: return mine.filter { $0.source == "desktop" }
        case .automated: return list.filter(\.automated)
        // Project pages include their automated runs (shown as one card per job at the bottom).
        case .project(let c): return list.filter { $0.cwd == c }
        case .group(let g): return list.filter { $0.cwd.hasPrefix(g + "/") }
        }
    }

    var sortMode: String { _ = revision; return ((Store.shared.get("_views") as? JSON)?[sidebar.key] as? JSON)?["sort"] as? String ?? "recent" }
    private var customOrder: [String] { ((Store.shared.get("_views") as? JSON)?[sidebar.key] as? JSON)?["order"] as? [String] ?? [] }

    /// Sessions for the current view, in display order. Search results keep relevance order.
    var visible: [SessionItem] {
        if query.hasPrefix("@") {   // an @ name, as other sessions use it
            let q = query.lowercased()
            let hits = all.filter { ($0.handle ?? "").lowercased().hasPrefix(q) }
            if !hits.isEmpty { return hits }
        }
        if !query.isEmpty { return results }   // automated runs come back too, folded into one card per job
        let list = filtered(all, sidebar)
        let byRecent: (SessionItem, SessionItem) -> Bool = { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
        switch sortMode {
        case "name": return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "custom":
            let pos = Dictionary(customOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            return list.filter { pos[$0.id] == nil }.sorted(by: byRecent) + list.filter { pos[$0.id] != nil }.sorted { pos[$0.id]! < pos[$1.id]! }
        default: return list.sorted(by: byRecent)
        }
    }

    func count(_ item: SidebarItem) -> Int { filtered(all, item).count }
    var selected: SessionItem? { all.first { $0.id == selection } ?? results.first { $0.id == selection } }

    func setSort(_ mode: String) {
        var views = (Store.shared.get("_views") as? JSON) ?? [:]
        var v = (views[sidebar.key] as? JSON) ?? [:]
        if mode == "custom" && v["order"] == nil { v["order"] = visible.map(\.id) }
        v["sort"] = mode; views[sidebar.key] = v
        Store.shared.set("_views", views); Store.shared.save(); revision += 1
    }

    /// Drag to reorder (My order): put `id` just before `target`.
    func move(_ id: String, before target: String) {
        guard id != target else { return }
        var order = visible.map(\.id)
        order.removeAll { $0 == id }
        order.insert(id, at: order.firstIndex(of: target) ?? order.count)
        var views = (Store.shared.get("_views") as? JSON) ?? [:]
        var v = (views[sidebar.key] as? JSON) ?? [:]
        v["sort"] = "custom"; v["order"] = order; views[sidebar.key] = v
        Store.shared.set("_views", views); Store.shared.save(); revision += 1
    }

    // MARK: sidebar tree (projects nested like Finder; folders holding 2+ projects become groups)

    var tree: [TreeRow] {
        _ = revision
        var info: [String: (name: String, n: Int, last: Date)] = [:]
        // A project's count: your sessions, plus one per automated job (not one per run).
        var jobs: [String: Set<String>] = [:]
        for s in all {
            if s.automated { if jobs[s.cwd, default: []].insert(AutomatedJob.key(s)).inserted == false { continue } }
            let cur = info[s.cwd]
            info[s.cwd] = (s.project, (cur?.n ?? 0) + 1, max(cur?.last ?? .distantPast, s.updated ?? .distantPast))
        }
        let pins = ((settings["pinnedLines"] as? [String]) ?? []).filter { info[$0] != nil }
        var rows: [TreeRow] = pins.map { TreeRow(path: $0, name: info[$0]!.name, group: false, depth: 0, count: info[$0]!.n, pinned: true, fold: "") }
        let rest = info.keys.filter { !pins.contains($0) }
        let restSet = Set(rest)
        let skip = Set(Names.groupSkip())
        var cand = Set<String>()
        for c in rest {
            var p = c
            while let r = p.range(of: "/", options: .backwards), r.lowerBound > p.startIndex {
                p = String(p[..<r.lowerBound])
                if !skip.contains(p) && !restSet.contains(p) { cand.insert(p) }
            }
        }
        var changed = true
        while changed {
            changed = false
            let everything = rest + Array(cand)
            for g in cand {
                let inside = everything.filter { $0.hasPrefix(g + "/") }
                let direct = inside.filter { o in !inside.contains { $0 != o && o.hasPrefix($0 + "/") } }
                if direct.count < 2 { cand.remove(g); changed = true }
            }
        }
        let nodes = rest + Array(cand)
        func parent(_ c: String) -> String? { nodes.filter { $0 != c && c.hasPrefix($0 + "/") }.max { $0.count < $1.count } }
        var kids: [String: [String]] = [:]
        for n in nodes { if let p = parent(n) { kids[p, default: []].append(n) } }
        func last(_ n: String) -> Date { ([info[n]?.last ?? .distantPast] + (kids[n] ?? []).map(last)).max()! }
        func count(_ n: String) -> Int { cand.contains(n) ? info.filter { $0.key.hasPrefix(n + "/") }.reduce(0) { $0 + $1.value.n } : info[n]?.n ?? 0 }
        func walk(_ n: String, _ depth: Int) {
            let ks = kids[n] ?? []
            let fold = ks.isEmpty ? "" : (folded.contains(n) ? "shut" : "open")
            rows.append(TreeRow(path: n, name: cand.contains(n) ? Names.folder(n) : info[n]!.name, group: cand.contains(n), depth: depth, count: count(n), pinned: false, fold: fold))
            if fold != "shut" { for k in ks.sorted(by: { last($0) > last($1) }) { walk(k, depth + 1) } }
        }
        for r in nodes.filter({ parent($0) == nil }).sorted(by: { last($0) > last($1) }) { walk(r, 0) }
        return rows
    }

    func togglePin(_ cwd: String) {
        var pins = (settings["pinnedLines"] as? [String]) ?? []
        let on = pins.contains(cwd)
        if on { pins.removeAll { $0 == cwd } } else { pins.append(cwd) }
        Store.shared.updateSettings { $0["pinnedLines"] = pins }; Store.shared.save(); revision += 1
        show(on ? "Unpinned" : "Pinned to the top", cwd: cwd)
    }

    // MARK: project look (display only; real folders are never renamed)

    func icon(for cwd: String, name: String, override: String? = nil) -> (emoji: String?, letter: String, color: Color, ink: Color) {
        _ = revision
        let emoji = (Store.shared.settings["lineIcons"] as? [String: String])?[cwd]
        let letter = name.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "?"
        let hex = override ?? (Store.shared.settings["projectColors"] as? [String: String])?[cwd]
        if let hex, !hex.isEmpty, let c = Color(hex: hex) { return (emoji, letter, c, inkFor(hex)) }
        var h: UInt32 = 0
        for ch in cwd.utf16 { h = h &* 31 &+ UInt32(ch) }
        let lines: [(String, String)] = [("#ee352e", "#fff"), ("#0039a6", "#fff"), ("#ff6319", "#fff"), ("#00933c", "#fff"), ("#fccc0a", "#111"), ("#b933ad", "#fff"),
                                         ("#6cbe45", "#111"), ("#a7a9ac", "#111"), ("#996633", "#fff"), ("#00add0", "#fff"), ("#808183", "#fff")]
        let l = lines[Int(h % UInt32(lines.count))]
        return (emoji, letter, Color(hex: l.0)!, Color(hex: l.1)!)
    }
    func inkFor(_ hex: String) -> Color {
        guard let v = UInt32(hex.dropFirst(), radix: 16) else { return .white }
        let r = Double(v >> 16), g = Double((v >> 8) & 255), b = Double(v & 255)
        return (r * 299 + g * 587 + b * 114) / 1000 > 160 ? Color(hex: "#111")! : .white
    }
    // MARK: pictures: project logos and your photo (saved only on this Mac, in ~/.clutch, readable by you only)

    private var logoCache: [String: NSImage] = [:]
    private var logoMissing: Set<String> = []
    /// A project's uploaded logo, if it has one. Used for its icon everywhere and on share cards.
    func logo(for cwd: String) -> NSImage? {
        _ = revision
        if let i = logoCache[cwd] { return i }
        if logoMissing.contains(cwd) { return nil }
        if let i = NSImage(contentsOf: CardFiles.logo(cwd)) { logoCache[cwd] = i; return i }
        logoMissing.insert(cwd); return nil
    }
    func setLogo(_ cwd: String, _ pic: (NSImage, Data)?) {
        if let (img, d) = pic { CardFiles.write(d, CardFiles.logo(cwd)); logoCache[cwd] = img; logoMissing.remove(cwd) }
        else { try? FileManager.default.removeItem(at: CardFiles.logo(cwd)); logoCache[cwd] = nil; logoMissing.insert(cwd) }
        revision += 1
    }
    /// Your photo, for your avatar in the app and on share cards.
    @Published var photo: NSImage? = NSImage(contentsOf: CardFiles.photo)
    func setPhoto(_ pic: (NSImage, Data)?) {
        if let (img, d) = pic { CardFiles.write(d, CardFiles.photo); photo = img }
        else { try? FileManager.default.removeItem(at: CardFiles.photo); photo = nil }
    }

    func projectColor(_ cwd: String) -> Color? { _ = revision; return ((Store.shared.settings["projectColors"] as? [String: String])?[cwd]).flatMap { Color(hex: $0) } }

    func saveProject(cwd: String, name: String, emoji: String, color: String) {
        let folder = Names.folder(cwd)
        let n = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if n.count > 60 { show("Keep the name under 60 characters."); return }
        let oldName = Names.project(cwd)
        Store.shared.updateSettings { st in
            var names = (st["projectNames"] as? [String: String]) ?? [:]
            if n.isEmpty || n == folder { names.removeValue(forKey: cwd) } else { names[cwd] = n }
            st["projectNames"] = names
            var icons = (st["lineIcons"] as? [String: String]) ?? [:]
            if emoji.isEmpty { icons.removeValue(forKey: cwd) } else { icons[cwd] = emoji }
            st["lineIcons"] = icons
            var colors = (st["projectColors"] as? [String: String]) ?? [:]
            if color.isEmpty { colors.removeValue(forKey: cwd) } else if color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil { colors[cwd] = color }
            st["projectColors"] = colors
        }
        Store.shared.save(); revision += 1
        let shown = n.isEmpty ? folder : n
        show(shown != oldName ? (shown == folder ? "Saved. Back to the folder name “\(folder)”" : "Saved. Shown as “\(shown)”; folder on your Mac is still “\(folder)”") : "Saved", cwd: cwd)
        refresh()
    }

    // MARK: session actions

    func toggleFavorite(_ id: String) {
        let fav = !(all.first { $0.id == id }?.favorite ?? false)
        updateState(id) { st in if fav { st["favorite"] = true } else { st.removeValue(forKey: "favorite") } }
        show(fav ? "★ Added to favorites" : "Removed from favorites", cwd: all.first { $0.id == id }?.cwd)
    }
    func rename(_ id: String, to name: String) {
        guard let s = all.first(where: { $0.id == id }) else { return }
        let v = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if v == s.title { return }
        updateState(id) { st in if v.isEmpty || v == s.autoTitle { st.removeValue(forKey: "name") } else { st["name"] = v.prefixChars(500) } }
        let label = v.isEmpty ? s.autoTitle : v
        switch settings["tabNames"] as? Bool {
        case nil where !v.isEmpty:
            // First rename: ask before Clutch Lab ever touches a Terminal tab's label.
            show("Renamed. Also show your session names on their Terminal tabs? Only the tab’s label changes, and Claude may replace it while it runs.", cwd: s.cwd, actions: [
                ToastAction(label: "Yes, name my tabs") { self.setSetting("tabNames", true); self.work.async { Live.shared.labelTab(id, label) }
                    self.show("Tabs will show your names. Change it anytime in Settings → Terminal tab names") },
                ToastAction(label: "No, only here") { self.setSetting("tabNames", false) }
            ])
        case true?:
            work.async { Live.shared.labelTab(id, label) }
            show(v.isEmpty ? "Name reset" : "Renamed, on its tab too", cwd: s.cwd)
        default:
            show(v.isEmpty ? "Name reset" : "Renamed", cwd: s.cwd)
        }
    }
    private func updateState(_ id: String, _ f: (inout JSON) -> Void) {
        var st = (Store.shared.get(id) as? JSON) ?? [:]
        f(&st)
        Store.shared.set(id, st.isEmpty ? nil : st); Store.shared.save()
        refresh()
    }

    func loadMessages(_ id: String) -> [JSON] {
        guard let s = Index.shared[id] else { return [] }
        return Array(s.messages.filter { ($0["role"] as? String) != "summary" }.suffix(40))
    }
    func resumeCommand(for id: String) -> String {
        guard let s = Index.shared[id] else { return "" }
        return Views.resumeCommand(["cwd": s.cwd, "id": s.id])
    }
    func requestSummaryIfNeeded(_ id: String) {
        work.async { if let s = Index.shared[id], Summaries.shared.needs(s) { SummaryWorker.shared.request(id) } }
    }
    func refreshSummary(_ id: String) {
        work.async { SummaryWorker.shared.request(id, force: true); DispatchQueue.main.async { self.refresh() } }
        show("Writing a fresh summary…")
    }

    /// Run engine work off the main thread; show its error, or `done`, as a toast.
    func background(_ job: @escaping () throws -> Void, done: String? = nil, cwd: String? = nil, after: (() -> Void)? = nil) {
        work.async {
            do {
                try job()
                DispatchQueue.main.async { if let done { self.show(done, cwd: cwd) }; after?(); self.refresh() }
            } catch {
                DispatchQueue.main.async { self.show(error.localizedDescription) }
            }
        }
    }

    /// Continue: jump to its window if it's open, else reopen it in Terminal (its old window first).
    func resume(_ id: String) {
        guard let s = all.first(where: { $0.id == id }) else { return }
        if s.canFocus { focusWindow(id); return }
        if s.running { show(s.runningIn == "desktop" ? "It's open in Claude Desktop. Switch to it there" : "It's already open in another app", cwd: s.cwd); return }
        withTerminal { self.doResume(id) }
    }

    func doResume(_ id: String, window: String? = nil, answer: String? = nil, remember: String = "once") {
        let cwd = all.first { $0.id == id }?.cwd
        resuming = id; box = nil
        show(window == nil && all.first(where: { $0.id == id })?.hasHome == true ? "Restoring in its old window…" : "Opening Terminal…", cwd: cwd)
        work.async {
            do {
                let r = (answer != nil && window != nil)
                    ? try Live.shared.resumeAnswering(id, tty: window!, answer: answer!, remember: remember)
                    : try Live.shared.openInTerminal(id, tty: window)
                DispatchQueue.main.async {
                    self.resuming = nil
                    self.show(r.where == "home" ? "Welcome back. Resumed in its original window" : "Resuming in a new window", cwd: cwd)
                    if !r.notices.isEmpty { self.box = DetailBox(kind: .info, title: "FYI", message: r.notices.joined(separator: "\n")) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.refresh() }
                }
            } catch let q as ShellQuestion {
                DispatchQueue.main.async {
                    self.resuming = nil
                    self.box = DetailBox(kind: .question, title: "Your Terminal is asking \(q.label)", message: q.localizedDescription,
                                         question: q.line, tty: q.tty, options: q.options, risky: q.risky)
                    self.watchForResume(id)
                }
            } catch {
                let cmd = Index.shared[id].map { Views.resumeCommand(["cwd": $0.cwd, "id": $0.id]) } ?? ""
                DispatchQueue.main.async {
                    self.resuming = nil
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(cmd, forType: .string)
                    self.box = DetailBox(kind: .problem, title: "Couldn’t open Terminal", message: error.localizedDescription, copied: true)
                }
            }
        }
    }

    /// While a shell question is up: notice when the session comes back on its own.
    private func watchForResume(_ id: String, tries: Int = 0) {
        guard tries < 120, box?.kind == .question, selection == id else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            self.refresh {
                if self.all.first(where: { $0.id == id })?.running == true { self.box = nil; self.show("You’re back in. Session resumed") }
                else { self.watchForResume(id, tries: tries + 1) }
            }
        }
    }

    /// "Show window": bring a session's reopened window forward without restarting anything in it.
    func showHome(_ id: String) {
        guard pendingTerminalAction == nil else { return }
        if sheet == nil, Permissions.terminal(ask: false) == .notAsked { withTerminal { self.showHome(id) }; return }
        let cwd = all.first { $0.id == id }?.cwd
        work.async {
            do { try Live.shared.showHome(id); DispatchQueue.main.async { self.show("Here’s its old window. Restore picks the session back up in it", cwd: cwd) } }
            catch { DispatchQueue.main.async { self.show(error.localizedDescription, cwd: cwd); self.refresh() } }
        }
    }

    /// Does this project have any Terminal windows open (live or reopened), so Focus has something to show?
    func hasOpenWindows(_ cwd: String) -> Bool { all.contains { $0.cwd == cwd && ($0.canFocus || $0.hasHome) } }
    /// A project (or folder) counts as in focus when any of its sessions is.
    func inFocus(_ cwd: String) -> Bool { focus.contains { $0.cwd == cwd || $0.cwd.hasPrefix(cwd + "/") } }
    func toggleFocus(_ cwd: String) { windowsAction(inFocus(cwd) ? "unfocus" : "focus", cwd) }
    func sessionInFocus(_ id: String) -> Bool { focus.contains { $0.id == id } }
    func toggleSessionFocus(_ id: String) { focusAction(sessionInFocus(id) ? "unfocus" : "focus", [id], label: all.first { $0.id == id }?.title ?? "Session") }

    /// macOS only lets Terminal take the front if the app in front hands it over, so Clutch Lab does that.
    static func bringTerminalForward() {
        guard let term = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal").first else { return }
        if #available(macOS 14.0, *) { NSApp.yieldActivation(to: term); term.activate() }
        else { term.activate(options: [.activateIgnoringOtherApps]) }
    }

    func focusWindow(_ id: String) {
        guard pendingTerminalAction == nil else { return }
        if sheet == nil, Permissions.terminal(ask: false) == .notAsked { withTerminal { self.focusWindow(id) }; return }
        let cwd = all.first { $0.id == id }?.cwd
        work.async {
            do { try Live.shared.focus(id); DispatchQueue.main.async { self.show("Jumped to its window", cwd: cwd) } }
            catch { DispatchQueue.main.async { self.box = DetailBox(kind: .problem, title: "Couldn’t find the window", message: error.localizedDescription); self.refresh() } }
        }
    }

    func answerAttention(_ s: SessionItem, answer: String, remember: String) {
        guard let tty = s.attention?.tty else { return }
        background({ try Live.shared.answer(s.id, tty: tty, answer: answer, remember: remember) }, done: "Answered “\(answer)”. Picking up your session", cwd: s.cwd) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.refresh() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self.refresh() }
        }
    }

    func askPreview(_ id: String) {
        background({ try Live.shared.askPreview(id) }, done: "Asked Claude to start the local preview. The link appears here once it’s running", cwd: all.first { $0.id == id }?.cwd)
    }

    /// Project page / sidebar: Focus means every open session in that project. Also Minimize and Show all.
    func windowsAction(_ action: String, _ path: String?) {
        switch action {
        case "focus", "unfocus":
            guard let path else { return }
            let name = all.first { $0.cwd == path }?.project ?? Names.folder(path)
            if action == "unfocus" { focusAction("unfocus", focus.filter { $0.cwd == path || $0.cwd.hasPrefix(path + "/") }.map(\.id), label: name); return }
            let add = NSEvent.modifierFlags.contains(.option)   // read at the click, before the lookup
            work.async {
                let ids = Live.shared.openSessions(in: path)
                DispatchQueue.main.async {
                    if ids.isEmpty { self.show("None of \(name)’s sessions are open in a Terminal window right now"); return }
                    self.focusAction("focus", ids, label: name, add: add)
                }
            }
        default:
            if sheet == nil, Permissions.terminal(ask: false) == .notAsked { withTerminal { self.windowsAction(action, path) }; return }
            work.async {
                do {
                    let r = action == "minimize" ? try Live.shared.minimize(project: path ?? "") : try Live.shared.showAllWindows()
                    DispatchQueue.main.async {
                        self.refresh()
                        if action == "minimize" { self.show(r.count > 0 ? "Minimized \(r.count) window\(r.count == 1 ? "" : "s")" : "Already minimized") }
                        else { self.show(r.count > 0 ? "\(r.count) window\(r.count == 1 ? "" : "s") back" : "Nothing to bring back") }
                    }
                } catch { DispatchQueue.main.async { self.show(error.localizedDescription) } }
            }
        }
    }

    /// Focus: these sessions in front, every other Terminal window minimized. Focusing another adds it.
    func focusAction(_ action: String, _ ids: [String], label: String, add: Bool? = nil) {
        guard !ids.isEmpty else { return }
        let add = add ?? NSEvent.modifierFlags.contains(.option)   // ⌥-click adds to focus; a plain click focuses only this
        if sheet == nil, Permissions.terminal(ask: false) == .notAsked { withTerminal { self.focusAction(action, ids, label: label, add: add) }; return }
        let short = label.count > 42 ? String(label.prefix(40)) + "…" : label
        let had = focus.count
        work.async {
            do {
                if action == "focus" { _ = try Live.shared.focus(ids, add: add) } else { _ = try Live.shared.unfocus(ids) }
                DispatchQueue.main.async {
                    let showAll = [ToastAction(label: "Show all") { self.windowsAction("showall", nil) }]
                    if action == "focus" { self.show(add && had > 0 ? "Added \(short) to focus" : "Focused on \(short). Everything else is minimized", actions: showAll) }
                    else { self.show("\(short) out of focus", actions: showAll) }
                    self.refresh()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.refresh() }   // after the rest finish minimizing
                }
            } catch { DispatchQueue.main.async { self.show(error.localizedDescription) } }
        }
    }

    // MARK: folders, copying, links

    func openFolder(_ cwd: String) {
        let known = Set(all.map(\.cwd))
        guard known.contains(cwd) || (!Names.groupSkip().contains(cwd) && known.contains { $0.hasPrefix(cwd + "/") }), !cwd.split(separator: "/").contains("..") else { show("Unknown project."); return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else { show("That folder isn’t there anymore. It may have been moved, renamed or deleted."); return }
        let url = URL(fileURLWithPath: cwd)
        // A folder macOS treats as an app or package would launch if opened: reveal it instead.
        if [".app", ".bundle", ".pkg", ".framework", ".plugin", ".workflow", ".action", ".prefpane"].contains("." + url.pathExtension.lowercased()) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
        show("Opened “\(Names.folder(cwd))” in Finder", cwd: known.contains(cwd) ? cwd : nil)
    }
    func copy(_ text: String, _ what: String? = nil) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        show(what ?? (text.hasPrefix("https://claude.ai") ? "Link copied" : text.hasPrefix("http") ? "Address copied: \(text)" : "Folder path copied: \(text)"))
    }
    func openLink(_ s: String) {
        guard let u = URL(string: s), ["http", "https"].contains(u.scheme ?? "") else { return }
        NSWorkspace.shared.open(u)
    }

    // MARK: settings + toasts

    func setSetting(_ key: String, _ value: Any?, toast msg: String? = nil) {
        Store.shared.updateSettings { st in st[key] = value }; Store.shared.save(); revision += 1
        if let msg { show(msg) }
    }

    func show(_ text: String, cwd: String? = nil, actions: [ToastAction] = []) {
        toastTimer?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { toast = Toast(text: text, cwd: cwd, actions: actions) }
        let w = DispatchWorkItem { [weak self] in withAnimation(.easeOut(duration: 0.25)) { self?.toast = nil } }
        toastTimer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (actions.isEmpty ? 2.8 : 10), execute: w)
    }

    func reindex() { refresh(force: true) { self.show("Sessions refreshed") } }

    // MARK: activity

    private var activityWanted = false
    /// Adds up Your activity. Never from a half-loaded history: until sessions are found it shows "loading"
    /// (activity stays nil) and adds up right after the first full refresh, so it never flashes zeros.
    func loadActivity(force: Bool = false) {
        if activity != nil && !force { return }
        guard loaded, !all.isEmpty else { activityWanted = true; return }
        activityWanted = false
        work.async { let a = Activity.summary(); DispatchQueue.main.async { self.activity = a } }
    }

    var daySessions: [SessionItem] {
        guard let d = activityDay, let day = activity?.days[d] else { return [] }
        return day.sessions.compactMap { id in all.first { $0.id == id } }.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
    }

    // MARK: keyboard (arrows move, Enter continues, F favorites, R renames, Esc clears, ? help)

    private func installKeys() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if self.sheet != nil || NSApp.keyWindow?.sheets.isEmpty == false { return e }
            let typing = (NSApp.keyWindow?.firstResponder as? NSTextView) != nil
            let cmd = e.modifierFlags.contains(.command)
            if e.keyCode == 53 {   // Esc
                if !self.query.isEmpty { self.query = ""; NSApp.keyWindow?.makeFirstResponder(nil); return nil }
                if typing { NSApp.keyWindow?.makeFirstResponder(nil); return nil }
                if self.selection != nil { self.selection = nil; return nil }
                return e
            }
            if cmd { return e }
            let list = (self.sidebar == .activity && self.query.isEmpty) ? self.daySessions : self.visible
            let idx = list.firstIndex { $0.id == self.selection }
            switch e.keyCode {
            case 125, 126:   // down, up
                if typing && (e.keyCode == 126 || !self.searchFocused) { return e }
                let n = e.keyCode == 125 ? min(list.count - 1, (idx ?? -1) + 1) : max(0, (idx ?? 1) - 1)
                if list.indices.contains(n) { self.selection = list[n].id; if typing { NSApp.keyWindow?.makeFirstResponder(nil) } }
                return nil
            case 36, 76:     // Enter
                if typing {
                    guard self.searchFocused else { return e }
                    if self.selection == nil, let f = list.first { self.selection = f.id }
                    NSApp.keyWindow?.makeFirstResponder(nil); return nil
                }
                if let s = self.selection { self.resume(s); return nil }
                return e
            default: break
            }
            if typing { return e }
            switch e.charactersIgnoringModifiers {
            case "f": if let s = self.selection { self.toggleFavorite(s); return nil }
            case "r": if self.selection != nil { self.editingTitle = true; return nil }
            case "?": self.sheet = .help; return nil
            default: break
            }
            return e
        }
    }
    var searchFocused = false
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    static let cobalt = Color(hex: "#4f63f0")!
    static let gold = Color(hex: "#e8b33a")!
}

func relative(_ d: Date?) -> String {
    guard let d else { return "" }
    let s = Date().timeIntervalSince(d)
    if s < 60 { return "just now" }
    if s < 3600 { return "\(Int(s / 60))m ago" }
    if s < 86400 { return "\(Int(s / 3600))h ago" }
    if s < 86400 * 7 { return "\(Int(s / 86400))d ago" }
    return d.formatted(.dateTime.month(.abbreviated).day())
}

func friendlyDay(_ d: Date?) -> String {
    guard let d else { return "" }
    let cal = Calendar.current
    let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day ?? 0
    if days <= 0 { return "Today, " + d.formatted(date: .omitted, time: .shortened) }
    if days == 1 { return "Yesterday" }
    if days < 7 { return d.formatted(.dateTime.weekday(.wide)) }
    return d.formatted(.dateTime.month(.abbreviated).day())
}

func bucket(_ d: Date?) -> String {
    guard let d else { return "Earlier" }
    let start = Calendar.current.startOfDay(for: Date())
    if d >= start { return "Today" }
    if d >= start.addingTimeInterval(-86400) { return "Yesterday" }
    if d >= start.addingTimeInterval(-6 * 86400) { return "This week" }
    if d >= start.addingTimeInterval(-29 * 86400) { return "This month" }
    return "Earlier"
}
