import SwiftUI
import AppKit

struct SheetHost: View {
    @EnvironmentObject var model: AppModel
    let sheet: Sheet
    var body: some View {
        Group {
            switch sheet {
            case .settings: SettingsSheet()
            case .restore: RestoreSheet()
            case .help: HelpSheet()
            case .editProject(let cwd): EditProjectSheet(cwd: cwd)
            case .closed(_, let text): ClosedTextSheet(text: text)
            case .share(let project): ShareSheet(project: project)
            case .welcome: WelcomeSheet()
            case .primer: TerminalPrimer()
            }
        }
        .foregroundColor(T.text)
        .background(T.panel)
    }
}

/// Modal chrome: title, intro, scrolling body, footer.
struct Modal<Content: View, Footer: View>: View {
    let title: String, intro: String
    var width: CGFloat = 560
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 21, weight: .heavy)).kerning(-0.4)
                Text(intro).font(.system(size: 13)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
            ScrollView { VStack(alignment: .leading, spacing: 18) { content() }.padding(.horizontal, 24).padding(.bottom, 16) }
            Rectangle().fill(T.line).frame(height: 1)
            HStack(spacing: 10) { footer() }.padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: width)
        .frame(minHeight: 260, maxHeight: 720)
    }
}

struct SetSection<Content: View>: View {
    let title: String
    var text: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .bold))
            if let text { Text(text).font(.system(size: 12.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true) }
            content()
        }
    }
}

struct RowCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        HStack(spacing: 10) { content() }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(T.panel2))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(T.line, lineWidth: 1))
    }
}

// MARK: - Settings

struct SettingsSheet: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("menuBar") private var menuBar = true
    @Environment(\.dismiss) private var dismiss
    @State private var closed: [JSON] = []
    var body: some View {
        let rules = (model.settings["answerRules"] as? [JSON]) ?? []
        Modal(title: "Settings", intro: "How Clutch Lab looks and behaves. Changes save right away.") {
            SetSection(title: "Appearance") {
                Picker("", selection: $model.appearance) { Text("Light").tag("light"); Text("Dark").tag("dark"); Text("Match my Mac").tag("system") }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 320)
            }
            SetSection(title: "You", text: "Your avatar and name, ready for share cards so you don’t upload them each time. They stay on this Mac.") {
                YouEditor()
            }
            SetSection(title: "Menu bar") {
                Toggle(isOn: $menuBar) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show Clutch Lab in the menu bar").font(.system(size: 13, weight: .semibold))
                        Text("Find a session, see what’s live and jump to its window from the top of your screen, without opening the app.").font(.system(size: 12)).foregroundColor(T.muted)
                    }
                }.toggleStyle(.checkbox)
            }
            SetSection(title: "Reopening sessions") {
                Toggle(isOn: Binding(get: { (model.settings["keepFullHistory"] as? Bool) ?? true },
                                     set: { model.setSetting("keepFullHistory", $0, toast: $0 ? "Reopened sessions will keep their full conversation" : "Reopened sessions may auto-compact again") })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep the full conversation (don’t auto-compact)").font(.system(size: 13, weight: .semibold))
                        Text("Claude Code can compact a session automatically when you come back to it, which loses detail. With this on, sessions opened from Clutch Lab stay intact; you can still type /compact yourself.").font(.system(size: 12)).foregroundColor(T.muted)
                    }
                }.toggleStyle(.checkbox)
            }
            SetSection(title: "Terminal tab names") {
                Toggle(isOn: Binding(get: { (model.settings["tabNames"] as? Bool) == true },
                                     set: { model.setSetting("tabNames", $0, toast: $0 ? "Tabs will show your session names" : "Clutch Lab won’t change tab names") })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show my session names on their Terminal tabs").font(.system(size: 13, weight: .semibold))
                        Text("When you rename a session, or Clutch Lab opens or restores one, its tab shows the name you gave it. Only the tab’s label changes; nothing in the session. Claude may replace it with its own title while it runs.").font(.system(size: 12)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }.toggleStyle(.checkbox)
            }
            SetSection(title: "Catch me up") {
                Toggle(isOn: Binding(get: { (model.settings["catchMeUp"] as? Bool) ?? true },
                                     set: { model.setSetting("catchMeUp", $0, toast: $0 ? "Catch me up is on" : "Catch me up is off") })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Write short “where was I” notes for each session").font(.system(size: 13, weight: .semibold))
                        Text("Uses your own Claude Code on this Mac (the same account you already use) to summarize a session in three short lines. Nothing goes anywhere else.").font(.system(size: 12)).foregroundColor(T.muted)
                    }
                }.toggleStyle(.checkbox)
            }
            SetSection(title: "Startup questions", text: "Some Terminal setups ask a question when a window starts. The first time, you answer it; Clutch Lab can remember that answer and reminds you each time it uses it. It never remembers or answers anything that looks sensitive (passwords, deleting, sudo).") {
                if rules.isEmpty { Text("Nothing remembered yet. When a question comes up, you’ll get the option.").font(.system(size: 12.5)).foregroundColor(T.muted) }
                ForEach(rules.indices, id: \.self) { i in
                    let r = rules[i]
                    RowCard {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r["label"] as? String ?? "").font(.system(size: 13, weight: .semibold))
                            Text("Answer “\(r["answer"] as? String ?? "")” · \(scopeText(r["scope"] as? String ?? ""))").font(.system(size: 12)).foregroundColor(T.muted)
                        }
                        Spacer()
                        Quick(label: "Forget") { Answers.remove(r["id"] as? String ?? ""); model.revision += 1; model.show("Forgotten. You’ll be asked next time") }
                    }
                }
                DisclosureGroup {
                    Text("Run this once in Terminal: `compaudit | xargs chmod g-w`. It stops other accounts on this Mac from changing zsh’s folders. zsh still checks every time, so you’d be warned if it ever comes back.")
                        .font(.system(size: 12)).foregroundColor(T.muted).textSelection(.enabled)
                } label: { Text("Make zsh’s “insecure directories” question go away for good").font(.system(size: 12.5)).foregroundColor(T.muted) }
            }
            SetSection(title: "Windows from your restart", text: "Terminal windows macOS reopened after a restart. Restore them, leave them alone, or close the ones you don’t need.") {
                Toggle(isOn: $model.autoRestore) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Restore them automatically").font(.system(size: 13, weight: .semibold))
                        Text("As soon as Clutch Lab finds them, every window matched by its conversation picks its session back up. Guesses and windows you left alone still wait for you. Remembered Terminal answers are used; anything else pauses just that window.")
                            .font(.system(size: 12)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }.toggleStyle(.switch)
                Quick(label: "Review windows") { model.openRestore(scope: nil) }
            }
            SetSection(title: "Recently closed", text: "When Clutch Lab closes a window for you, it keeps a copy of the window’s text here (last 30, only on this Mac).") {
                if closed.isEmpty { Text("Nothing closed yet.").font(.system(size: 12.5)).foregroundColor(T.muted) }
                ForEach(closed.indices, id: \.self) { i in
                    let c = closed[i]
                    RowCard {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(nonEmpty(c["window"] as? String) ?? "Terminal window").font(.system(size: 13, weight: .semibold))
                            Text("Closed \(friendlyDay(Date(timeIntervalSince1970: c["at"] as? Double ?? 0)))" + ((c["folder"] as? String).flatMap(nonEmpty).map { " · 📁 " + ($0 == "~" ? "Home folder" : $0) } ?? ""))
                                .font(.system(size: 12)).foregroundColor(T.muted)
                            Text(c["preview"] as? String ?? "").font(.system(size: 12)).foregroundColor(T.muted).lineLimit(1)
                        }
                        Spacer()
                        Quick(label: "View text") {
                            if let id = c["id"] as? String, let t = Live.shared.closedText(id) { model.sheet = .closed(id, t) } else { model.show("That copy isn’t there anymore.") }
                        }
                    }
                }
            }
            LicenseSection()
            SetSection(title: "Your privacy") {
                Text("🔒 Your conversations never leave this Mac. Clutch Lab shows you what Claude Code already saves here, and keeps only your own labels (favorites, names, colors) in ~/.clutch, readable by you only.")
                    .font(.system(size: 12.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Spacer()
            PrimaryButton(label: "Done") { dismiss(); model.refresh() }.keyboardShortcut(.defaultAction)
        }
        .onAppear { closed = Live.shared.closed }
    }
    func scopeText(_ scope: String) -> String {
        scope == "all" ? "Every session" : "Only in " + (model.all.first { $0.cwd == scope }?.project ?? Names.folder(scope))
    }
}

// MARK: - Restore after a restart

/// Counts what happened to each window in a Restore-all, for one honest summary at the end.
final class RestoreTally {
    let total: Int; private(set) var started = 0, questions = 0, failed = 0
    init(total: Int) { self.total = total }
    func add(_ o: Live.RestoreOutcome) { switch o { case .started: started += 1; case .question: questions += 1; case .failed: failed += 1 } }
    var done: Bool { started + questions + failed >= total }
    var summary: String {
        var parts = ["Restored \(started) of \(total)"]
        if questions > 0 { parts.append("\(questions) waiting on a startup question (see Needs attention)") }
        if failed > 0 { parts.append("\(failed) couldn’t be restored (closed or already busy)") }
        return parts.joined(separator: ". ")
    }
}

struct RestoreSheet: View {
    @State private var renaming: String?   // the window whose session is being renamed
    @State private var choosing: String?   // the window whose session picker is open
    @State private var draft = ""
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var plan: [Live.PlanRow]?
    @State private var picks: [String: String] = [:]      // tty -> session id ("" = don't restore)
    @State private var sent: [String: String] = [:]       // tty -> what happened
    @State private var confirmClose: String?
    @State private var live = 0
    @State private var showAll = false
    @State private var restoreError: String?
    @State private var working: Set<String> = []          // ttys being restored right now
    @State private var refreshing = true                   // still double-checking the windows
    @State private var gone: Set<String> = []             // ttys of windows closed since this opened (e.g. in Terminal)
    @State private var notes: [String: String] = [:]      // tty -> a problem to show on that row (not a toast behind the sheet)
    private let ticker = Timer.publish(every: 3, on: .main, in: .common).autoconnect()
    /// Opened from inside a project: just that project's windows, with a switch to see every one.
    var scope: String? { showAll ? nil : model.restoreScope }
    var scopeName: String {
        guard let p = model.restoreScope else { return "" }
        return model.all.first { $0.cwd == p }?.project ?? Names.folder(p)
    }
    func inScope(_ r: Live.PlanRow) -> Bool { inScope(r, scope) }
    func inScope(_ r: Live.PlanRow, _ scope: String?) -> Bool {
        guard let p = scope else { return true }
        guard let cwd = r.sid.flatMap({ id in model.all.first { $0.id == id }?.cwd }) else { return false }
        let exact = model.all.contains { $0.cwd == p }
        return exact ? cwd == p : (cwd == p || cwd.hasPrefix(p + "/"))
    }
    var shownPlan: [Live.PlanRow]? { plan.map { $0.filter { inScope($0) } } }
    var body: some View {
        Modal(title: "Pick up where you left off",
              intro: "Your Mac reopened these Terminal windows after the restart, but Claude isn’t running in them yet. Restore brings each conversation back in its own window, exactly where it was.", width: 640) {
            if model.restoreScope != nil, let all = plan {
                HStack(spacing: 8) {
                    Segmented(options: [("project", "\(scopeName) (\(all.filter { inScope($0, model.restoreScope) }.count))"), ("all", "All windows (\(all.count))")],
                              value: showAll ? "all" : "project") { showAll = $0 == "all" }
                    Spacer()
                }
                .padding(.bottom, 4)
            }
            if refreshing && plan != nil {
                HStack(spacing: 6) { ProgressView().controlSize(.small).scaleEffect(0.7); Text("Double-checking your windows…").font(.system(size: 12)).foregroundColor(T.muted) }
            }
            if let plan = shownPlan {
                if plan.isEmpty { Text(scope != nil ? "None of \(scopeName)’s windows are waiting. Switch to All windows to see the rest." : "No old Claude windows found. Everything is either live or closed.").foregroundColor(T.muted).padding(.vertical, 12) }
                VStack(alignment: .leading, spacing: 8) {
                    if !plan.isEmpty { listHead(plan) }
                    ForEach(Array(plan.enumerated()), id: \.element.id) { i, r in
                        if r.leftAlone && !plan.prefix(i).contains(where: \.leftAlone) {
                            Text("Windows you left as they are").font(.system(size: 12, weight: .semibold)).foregroundColor(T.muted).padding(.top, 10)
                        }
                        row(r)
                    }
                }
                if let e = restoreError { Text(e).font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.attn).fixedSize(horizontal: false, vertical: true) }
            } else {
                HStack { ProgressView(); Text("Looking at your Terminal windows…").foregroundColor(T.muted) }.padding(.vertical, 20)
            }
        } footer: {
            Text(live == 0 ? "Sessions already running aren’t affected." : "\(live) running session\(live == 1 ? "" : "s") won’t be touched.").font(.system(size: 12)).foregroundColor(T.muted)
            Spacer()
            PrimaryButton(label: "Done", primary: false) { done() }
            PrimaryButton(label: goLabel, disabled: chosen.isEmpty || duplicate) { restoreAll() }.keyboardShortcut(.defaultAction)
        }
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in recheck() }
        .onReceive(ticker) { _ in recheck() }
    }

    /// "7 windows · 7 selected" with a select-all / none switch.
    func listHead(_ plan: [Live.PlanRow]) -> some View {
        let open = plan.filter { !gone.contains($0.tty) && sent[$0.tty] == nil }
        let back = plan.filter { sent[$0.tty] != nil }.count
        let allOn = !open.isEmpty && open.allSatisfy { !(picks[$0.tty] ?? "").isEmpty }
        return HStack {
            Text(open.isEmpty ? "All done" : "\(chosen.count) of \(open.count) selected" + (back > 0 ? " · \(back) back" : ""))
                .font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.muted)
            Spacer()
            if !open.isEmpty {
                Button(allOn ? "Select none" : "Select all") {
                    for r in open { if allOn { picks[r.tty] = "" } else if (picks[r.tty] ?? "").isEmpty, let id = r.sid ?? r.candidates.first { picks[r.tty] = id } }
                }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.text)
            }
        }
    }

    var chosen: [(tty: String, sid: String)] { (shownPlan ?? []).filter { !gone.contains($0.tty) }.filter { sent[$0.tty] == nil }.compactMap { r in (picks[r.tty]).flatMap(nonEmpty).map { (r.tty, $0) } } }
    var duplicate: Bool { Set(chosen.map(\.sid)).count != chosen.count }
    var goLabel: String { duplicate ? "Same session picked twice" : chosen.isEmpty ? "Nothing to restore" : "Restore \(chosen.count) window\(chosen.count == 1 ? "" : "s")" }

    /// Opens instantly with what the background check already knows, then refreshes quietly behind it
    /// (re-reading 30 windows took 10-20 seconds before anything showed).
    func load() {
        DispatchQueue.global(qos: .userInitiated).async {
            let quick = Live.shared.restorePlan(fresh: false), l = Running.shared.sessions().count
            DispatchQueue.main.async { apply(quick); live = l }
            let fresh = Live.shared.restorePlan(fresh: true)
            DispatchQueue.main.async { apply(fresh); refreshing = false }
        }
    }
    /// New rows get their suggested pick; rows you've already changed keep your choice.
    func apply(_ p: [Live.PlanRow]) {
        for r in p where picks[r.tty] == nil { picks[r.tty] = r.leftAlone ? "" : (r.sid ?? "") }
        plan = p
    }

    @ViewBuilder func row(_ r: Live.PlanRow) -> some View {
        if gone.contains(r.tty) && sent[r.tty] == nil {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle").foregroundColor(T.muted)
                Text("🪟 \(r.sid.flatMap { id in model.all.first { $0.id == id }?.title } ?? (r.window.isEmpty ? "Terminal window" : r.window))").font(.system(size: 12.5, weight: .semibold)).lineLimit(1).foregroundColor(T.muted)
                Text("Closed").font(.system(size: 12)).foregroundColor(T.muted)
                Spacer()
            }
            .padding(12).background(RoundedRectangle(cornerRadius: 14).fill(T.panel2.opacity(0.5)))
            .help("This window was closed, so there’s nothing to restore in it. Its session is still in your list.")
        } else { liveRow(r) }
    }

    @ViewBuilder func liveRow(_ r: Live.PlanRow) -> some View {
        let pick = picks[r.tty] ?? ""
        let done = sent[r.tty]
        let s = pick.isEmpty ? nil : model.all.first { $0.id == pick }
        let win = r.window.isEmpty ? "Terminal window" : r.window
        let unsure = r.how != "sure"
        let busy = working.contains(r.tty)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                // Left: one clear state. Checkbox = included in Restore; spinner while restoring; green check once back.
                Group {
                    if done != nil { Image(systemName: "checkmark.circle.fill").foregroundColor(T.live) }
                    else if busy { ProgressView().controlSize(.small).scaleEffect(0.8) }
                    else {
                        Button { toggle(r) } label: {
                            Image(systemName: pick.isEmpty ? "circle" : "checkmark.circle.fill")
                                .foregroundColor(pick.isEmpty ? T.lineStrong : T.accent)
                        }.buttonStyle(.plain).help(pick.isEmpty ? "Include this window" : "Leave this window as it is")
                    }
                }
                .font(.system(size: 19)).frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s?.title ?? win).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .foregroundColor(pick.isEmpty && done == nil ? T.muted : T.text)
                        .help(s != nil && s?.title != win ? "Terminal calls this window “\(win)”" : "")
                    Text(subtitle(r, s, done: done)).font(.system(size: 12)).foregroundColor(T.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                if done != nil {
                    Quick(label: "Go to window", icon: "arrow.up.right") { act(r) { try Live.shared.bringForward(tty: r.tty) } }
                } else {
                    IconButton(icon: "eye", help: "Peek at this window in Terminal") { act(r) { try Live.shared.showTab(r.tty) } }
                    Menu {
                        Button(pick.isEmpty ? "Restore this one now" : "Restore just this one now") { restoreOne(r) }.disabled(pick.isEmpty || busy)
                        Button("Choose a different session…") { choosing = choosing == r.tty ? nil : r.tty }
                        if !pick.isEmpty { Button("Rename session…") { draft = title(pick); renaming = r.tty } }
                        Divider()
                        Button("Close this Terminal window…") { confirmClose = r.tty }
                    } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundColor(T.muted).frame(width: 22, height: 22) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More")
                }
            }
            // Only ask for a decision when there's a real one to make.
            if done == nil && (choosing == r.tty || (unsure && !r.leftAlone)) {
                VStack(alignment: .leading, spacing: 6) {
                    if unsure && choosing != r.tty {
                        Label(r.how == "folder" ? "Best guess from its folder. Check it’s the right session." : "Couldn’t tell which session this was. Pick one, or leave it.",
                              systemImage: "questionmark.circle").font(.system(size: 12)).foregroundColor(T.goldText)
                    }
                    picker(r, pick)
                }.padding(.leading, 34)
            }
            if renaming == r.tty, !pick.isEmpty {
                HStack(spacing: 6) {
                    TextField("Session name", text: $draft).textFieldStyle(.roundedBorder)
                        .onSubmit { model.rename(pick, to: draft); renaming = nil }
                    Quick(label: "Save", style: .go) { model.rename(pick, to: draft); renaming = nil }
                    Quick(label: "Cancel") { renaming = nil }
                }.padding(.leading, 34)
            }
            if let n = notes[r.tty] {
                Text(n).font(.system(size: 12)).foregroundColor(T.attn).fixedSize(horizontal: false, vertical: true).padding(.leading, 34)
            }
            if confirmClose == r.tty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Close this Terminal window?").font(.system(size: 13, weight: .semibold))
                    Text("Claude isn’t running in it, so nothing stops. Clutch Lab keeps a copy of its text in Settings → Recently closed." + (r.sid != nil ? " The session stays in your list." : ""))
                        .font(.system(size: 12)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Quick(label: "Keep it") { confirmClose = nil }
                        Quick(label: "Close window", style: .attn) { close(r) }
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(T.attn.opacity(0.06))).padding(.leading, 34)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12).fill(T.panel2))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(T.line, lineWidth: 1))
    }

    /// One quiet line: where it's from and when you last talked, or what happened.
    func subtitle(_ r: Live.PlanRow, _ s: SessionItem?, done: String?) -> String {
        if done != nil { return "Back in its window" }
        if working.contains(r.tty) { return "Restoring…" }
        if s == nil { return r.leftAlone ? "Left as it is" : "Won’t be restored" }
        var parts = [String]()
        if let p = s.map(\.project), !p.isEmpty { parts.append(p) }
        if let u = s?.updated { parts.append("last message " + relative(u)) }
        if r.question && !r.questionAuto { parts.append("will ask a startup question") }
        return parts.joined(separator: " · ")
    }
    func toggle(_ r: Live.PlanRow) {
        if (picks[r.tty] ?? "").isEmpty {
            let id = r.sid ?? r.candidates.first ?? ""
            if id.isEmpty { choosing = r.tty; return }
            picks[r.tty] = id
            if r.leftAlone { Live.shared.setLeftAlone([r.tty], undo: true) }
        } else { picks[r.tty] = "" }
    }
    func picker(_ r: Live.PlanRow, _ pick: String) -> some View {
        Picker("", selection: Binding(get: { pick }, set: { v in
            picks[r.tty] = v; choosing = nil
            if !v.isEmpty && r.leftAlone { Live.shared.setLeftAlone([r.tty], undo: true) }
        })) {
            Text("Don’t restore this window").tag("")
            if !r.candidates.isEmpty {
                Section("Sessions from \(r.folder ?? "this folder")") { ForEach(r.candidates, id: \.self) { c in Text(title(c)).tag(c) } }
            }
            Section(r.candidates.isEmpty ? "Your sessions" : "Other sessions") {
                ForEach(model.all.filter { !$0.running && !r.candidates.contains($0.id) }.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }) { s in
                    Text("\(s.title) · \(s.project)").tag(s.id)
                }
            }
        }
        .labelsHidden()
    }

    func title(_ id: String) -> String { model.all.first { $0.id == id }?.title ?? "Unknown session" }

    func restoreOne(_ r: Live.PlanRow) {
        guard let sid = picks[r.tty].flatMap(nonEmpty) else { notes[r.tty] = "Pick which session this window should bring back first"; return }
        guard !working.contains(r.tty) else { return }
        notes[r.tty] = nil; working.insert(r.tty)
        DispatchQueue.global().async {
            do {
                _ = try Live.shared.restore([(r.tty, sid)]) { tty, outcome in
                    DispatchQueue.main.async { report(tty, sid, outcome) }
                }
            } catch { DispatchQueue.main.async { working.remove(r.tty); problem(r, error) } }
        }
    }
    /// What really happened to a window, shown on its row.
    func report(_ tty: String, _ sid: String, _ outcome: Live.RestoreOutcome) {
        working.remove(tty)
        switch outcome {
        case .started: sent[tty] = "✓ “\(title(sid))” is back in this window"; notes[tty] = nil; model.forgetHome(sid)
        case .question: notes[tty] = "This window is waiting for an answer. Use Show window to answer it there, and Clutch Lab will pick the session up."
        case .failed(let m): notes[tty] = m
        }
        model.updateRestorable(); model.refresh()
    }
    /// Run a window action; problems show on the row itself, and a window that's gone is marked Closed.
    func act(_ r: Live.PlanRow, _ job: @escaping () throws -> Void) {
        notes[r.tty] = nil
        DispatchQueue.global().async {
            do { try job() } catch { DispatchQueue.main.async { problem(r, error) } }
        }
    }
    func problem(_ r: Live.PlanRow, _ error: Error) {
        confirmClose = nil
        DispatchQueue.global().async {
            let open = Set(((try? Terminal.windows()) ?? []).flatMap { $0.ttys })
            DispatchQueue.main.async {
                if !open.isEmpty && !open.contains(r.tty) { gone.insert(r.tty) } else { notes[r.tty] = error.localizedDescription }
            }
        }
    }
    /// Windows closed outside Clutch Lab (in Terminal itself) turn into a quiet "Closed" row.
    func recheck() {
        guard let plan, !plan.isEmpty else { return }
        DispatchQueue.global().async {
            guard Terminal.isRunning, let wins = try? Terminal.windows() else { return }
            let open = Set(wins.flatMap { $0.ttys })
            let running = Running.shared.sessions()
            DispatchQueue.main.async {
                let nowGone = Set(plan.map(\.tty)).subtracting(open)
                // Closed in Terminal: forget it everywhere right away (cards, banner), not after the next full check.
                for r in plan where nowGone.contains(r.tty) && !gone.contains(r.tty) {
                    Live.shared.forgetTab(r.tty); model.forgetHome(r.sid ?? picks[r.tty].flatMap(nonEmpty))
                }
                if nowGone != gone { model.updateRestorable() }
                gone = nowGone
                // A session that's running again (e.g. after you answered a question in Terminal) is restored.
                for r in plan where sent[r.tty] == nil {
                    if let sid = picks[r.tty].flatMap(nonEmpty), running[sid] != nil {
                        sent[r.tty] = "✓ “\(title(sid))” is back"; notes[r.tty] = nil; working.remove(r.tty)
                    }
                }
            }
        }
    }
    func close(_ r: Live.PlanRow) {
        DispatchQueue.global().async {
            do { try Live.shared.closeWindow(r.tty); DispatchQueue.main.async { sent[r.tty] = "✓ Closed. A copy of its text is in Settings → Recently closed"; confirmClose = nil; model.forgetHome(r.sid ?? picks[r.tty].flatMap(nonEmpty)); model.updateRestorable(); model.refresh() } }
            catch { DispatchQueue.main.async { problem(r, error) } }
        }
    }
    /// Restores in the background after the window closes, then one summary of what really happened.
    func restoreAll() {
        let c = chosen
        let m = model
        let tally = RestoreTally(total: c.count)
        DispatchQueue.global().async {
            do {
                let r = try Live.shared.restore(c) { _, outcome in
                    DispatchQueue.main.async {
                        tally.add(outcome)
                        m.refresh()
                        if tally.done { m.show(tally.summary) }
                    }
                }
                DispatchQueue.main.async {
                    dismiss()
                    m.show("Restoring \(r.count) window\(r.count == 1 ? "" : "s")…")
                }
            } catch { DispatchQueue.main.async { recheck(); restoreError = error.localizedDescription } }
        }
    }
    /// Windows set to "Don't restore" stop counting in the banner (still listed here, faded).
    func done() {
        let ttys = (plan ?? []).filter { sent[$0.tty] == nil && (picks[$0.tty] ?? "").isEmpty && !$0.leftAlone }.map(\.tty)
        if !ttys.isEmpty {
            Live.shared.setLeftAlone(ttys, undo: false)
            model.show("Left \(ttys.count == 1 ? "that window" : "\(ttys.count) windows") alone. Find \(ttys.count == 1 ? "it" : "them") again under Settings → Windows from your restart")
        }
        dismiss(); model.updateRestorable(); model.refresh()
    }
}

// MARK: - You: your avatar and name (shared with the share dialog)

struct YouEditor: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("card.name") private var name = ""
    @AppStorage("card.avatar") private var emoji = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DropZone(title: "Drag a photo here", hasPicture: model.photo != nil, size: 240, square: true, circle: true,
                     onRemove: { model.setPhoto(nil) }) { Avatar(size: 48) } onImage: { model.setPhoto($0) }
            TextField("Your name or handle", text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 300)
                .onChange(of: name) { v in if v.count > 22 { name = String(v.prefix(22)) } }
            if model.photo == nil {
                Flow(spacing: 6, lineSpacing: 6) {
                    Text("No photo? Use").font(.system(size: 12)).foregroundColor(T.muted).frame(height: 28)
                    chip("Initial", on: emoji.isEmpty) { emoji = "" }
                    ForEach(["🎧", "✨", "🦋", "🌙", "🍒"], id: \.self) { e in chip(e, on: emoji == e) { emoji = e } }
                }
            }
        }
    }
    func pick() { if let pic = CardFiles.pickImage(size: 240, square: true) { model.setPhoto(pic) } }
    func chip(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 13, weight: .semibold)).fixedSize().padding(.horizontal, 8).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? T.panel : T.panel2))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? T.text : T.line, lineWidth: on ? 1.5 : 1))
        }.buttonStyle(.plain)
    }
}

// MARK: - Edit project (display name, color, icon); nothing on disk is renamed

struct EditProjectSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let cwd: String
    @State private var name = ""
    @State private var emoji = ""
    @State private var color = ""
    @State private var search = ""
    @State private var logo: NSImage?
    @State private var logoData: Data?
    @State private var logoChanged = false
    static let colors = ["#ee352e", "#ff6319", "#fccc0a", "#00933c", "#0039a6", "#b933ad", "#808183"]
    static let starters = ["🚀","💡","🎧","🎨","📈","💰","🧪","🛠️","📦","🚚","🏠","🚗","🎬","🎵","📚","✍️","🧠","🤝","🛍️","📊","🌱","🔥","⭐","💼","🧾","🗂️","🎯","☕","🌎","🏆","🍳","❤️"]
    var folder: String { Names.folder(cwd) }
    var body: some View {
        Modal(title: "Edit project", intro: "Changes how this project looks in Clutch Lab only.", width: 500) {
            SetSection(title: "Display name") {
                HStack(spacing: 10) {
                    ProjectIcon(cwd: cwd, name: name.isEmpty ? folder : name, size: 32, override: color, emojiOverride: .some(emoji.isEmpty ? nil : emoji), logoOverride: .some(logo))
                    TextField("", text: $name).textFieldStyle(.roundedBorder).font(.system(size: 15, weight: .semibold)).onSubmit(save)
                }
                Text("🔒 Only the name shown here changes. Your folder on your Mac stays “\(folder)”. Nothing on your computer is renamed or moved.").font(.system(size: 12)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Quick(label: "Open in Finder", icon: "folder") { model.openFolder(cwd) }
                    Quick(label: "Copy path", icon: "doc.on.doc") { model.copy(cwd) }
                    if name.trimmingCharacters(in: .whitespaces) != folder { Quick(label: "↺ Use the folder name") { name = folder } }
                }
            }
            SetSection(title: "Color", text: "Tints every card from this project, so you can spot them while scrolling. Also colors the letter icon.") {
                HStack(spacing: 10) {
                    swatch("", Color.clear)
                    ForEach(Self.colors, id: \.self) { c in swatch(c, Color(hex: c)!) }
                }
            }
            SetSection(title: "Icon", text: "Use your own logo, or pick an emoji below. A logo is also used on this project’s share cards, so you only add it once.") {
                DropZone(title: "Drag a logo here", hasPicture: logo != nil, size: 256, square: false,
                         onRemove: { logo = nil; logoData = nil; logoChanged = true }) {
                    ProjectIcon(cwd: cwd, name: name.isEmpty ? folder : name, size: 48, override: color, emojiOverride: .some(emoji.isEmpty ? nil : emoji), logoOverride: .some(logo))
                } onImage: { pic in logo = pic.0; logoData = pic.1; logoChanged = true; emoji = "" }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundColor(T.muted)
                    TextField("Search every emoji: music, car, money…", text: $search).textFieldStyle(.plain)
                        .onChange(of: search) { v in
                            // an emoji typed or picked with the Mac picker: select it
                            let t = v.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty && t.unicodeScalars.allSatisfy({ !$0.isASCII }) { emoji = t; search = ""; dropLogo() }
                        }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10).fill(T.panel2))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(T.lineStrong, lineWidth: 1))
                let list = search.isEmpty ? Self.starters : EmojiList.search(search)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 6) {
                    if search.isEmpty {
                        tile(on: emoji.isEmpty && logo == nil) { ProjectIcon(cwd: cwd, name: name.isEmpty ? folder : name, size: 24, override: color, emojiOverride: .some(nil), logoOverride: .some(nil)) } action: { emoji = ""; dropLogo() }
                        if !emoji.isEmpty && !Self.starters.contains(emoji) { tile(on: logo == nil) { Text(emoji).font(.system(size: 22)) } action: {} }
                    }
                    ForEach(list, id: \.self) { e in tile(on: e == emoji && logo == nil) { Text(e).font(.system(size: 22)) } action: { emoji = e; dropLogo() } }
                }
                Text(search.isEmpty ? "Tip: in the search box, Control+⌘+Space opens the Mac emoji picker too." : list.isEmpty ? "No emoji found for “\(search)”. Try another word, like “star” or “book”." : "\(list.count == 40 ? "Top 40 matches" : "\(list.count) match\(list.count == 1 ? "" : "es")") for “\(search)”")
                    .font(.system(size: 12)).foregroundColor(T.muted)
            }
        } footer: {
            Spacer()
            PrimaryButton(label: "Cancel", primary: false) { dismiss() }.keyboardShortcut(.cancelAction)
            PrimaryButton(label: "Save") { save() }.keyboardShortcut(.defaultAction)
        }
        .onAppear {
            name = Names.project(cwd)
            emoji = (model.settings["lineIcons"] as? [String: String])?[cwd] ?? ""
            color = (model.settings["projectColors"] as? [String: String])?[cwd] ?? ""
            logo = model.logo(for: cwd)
        }
    }
    func swatch(_ hex: String, _ c: Color) -> some View {
        Button { color = hex } label: {
            ZStack {
                Circle().fill(hex.isEmpty ? T.panel2 : c).frame(width: 28, height: 28)
                if hex.isEmpty { Image(systemName: "slash.circle").foregroundColor(T.muted) }
            }
            .overlay(Circle().stroke(color == hex ? T.text : T.line, lineWidth: color == hex ? 2.5 : 1).padding(-3))
        }.buttonStyle(.plain).help(hex.isEmpty ? "No color" : hex)
    }
    func tile<V: View>(on: Bool, @ViewBuilder _ v: () -> V, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            v().frame(maxWidth: .infinity).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(on ? T.panel : T.panel2))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? T.text : T.line, lineWidth: on ? 2 : 1))
        }.buttonStyle(.plain)
    }
    func dropLogo() { if logo != nil { logo = nil; logoData = nil; logoChanged = true } }
    func save() {
        if logoChanged {
            if let logo, let logoData { model.setLogo(cwd, (logo, logoData)) } else if logo == nil { model.setLogo(cwd, nil) }
        }
        model.saveProject(cwd: cwd, name: name, emoji: emoji, color: color)
        dismiss()
    }
}

// MARK: - Help

struct HelpSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Modal(title: "Getting around", intro: "Keyboard shortcuts and what the badges on cards mean.", width: 520) {
            SetSection(title: "Shortcuts") {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    ForEach([("⌘K", "Search everything"), ("↑ ↓", "Move through sessions"), ("↵", "Open & continue, or jump to its window if it’s open"),
                             ("F", "Favorite"), ("R", "Rename"), ("Esc", "Clear search, or close the open session"), ("⌘R", "Refresh"), ("⌘,", "Settings"), ("?", "This help")], id: \.0) { k, v in
                        GridRow {
                            Text(k).font(.mono(12, .semibold)).padding(.horizontal, 7).padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(T.panel2)).overlay(RoundedRectangle(cornerRadius: 6).stroke(T.line, lineWidth: 1))
                            Text(v).font(.system(size: 13))
                        }
                    }
                }
            }
            SetSection(title: "Badges") {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow { Badge(kind: .working, text: "Composing…"); Text("Claude is working. Shows what Claude says it’s doing").font(.system(size: 13)) }
                    GridRow { Badge(kind: .attn, text: "Needs you"); Text("Waiting on your answer or approval").font(.system(size: 13)) }
                    GridRow { Badge(kind: .live, text: "Live"); Text("Open in a window, waiting for you").font(.system(size: 13)) }
                    GridRow { Badge(kind: .home, text: "Window waiting"); Text("Its old window is open after a restart").font(.system(size: 13)) }
                    GridRow { Badge(kind: .urlOn, text: "localhost:3000"); Text("Its local preview is running. Click to open").font(.system(size: 13)) }
                    GridRow { Badge(kind: .url, text: "no badge"); Text("Not running. Continue brings it right back").font(.system(size: 13)) }
                }
            }
        } footer: {
            Spacer()
            PrimaryButton(label: "Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Text from a closed window

struct ClosedTextSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let text: String
    var clean: String {
        text.components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }.joined(separator: "\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var body: some View {
        let t = clean
        Modal(title: "Text from the closed window", intro: "Everything that was in the window when it closed (\(t.components(separatedBy: "\n").count) lines). It opens at the bottom, where the most recent text is.", width: 680) {
            ScrollViewReader { p in
                ScrollView {
                    Text(t).font(.mono(12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(height: 420)
                .background(RoundedRectangle(cornerRadius: 12).fill(T.panel2))
                .onAppear { p.scrollTo("end") }
            }
        } footer: {
            Spacer()
            PrimaryButton(label: "Copy all", primary: false) { model.copy(t, "Copied") }
            PrimaryButton(label: "Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }
}
