import SwiftUI
import AppKit

// MARK: - Right panel: the Open Sessions board, or the selected session

struct DetailView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Group {
            if let s = model.selected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        DetailHeader(s: s)
                        if let a = s.attention { AttentionPanel(s: s, a: a) }
                        if s.running { LiveCard(s: s) }
                        if let b = model.box { BoxView(s: s, box: b) }
                        LocalPreview(s: s)
                        Artifacts(s: s)
                        CatchUp(s: s)
                        if !s.cwdExists {
                            Note(kind: .problem, title: "Folder not found", text: "This project’s folder was moved or deleted, so the session can’t be reopened. You can still read it here.")
                        }
                        FactLine(s: s)
                        Conversation(s: s)
                        TechDetails(s: s)
                    }
                    .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 40)
                    .background(OverlayScrollers())
                }
                .id(s.id)
            } else {
                ScrollView {
                    Board().padding(24)
                        .background(OverlayScrollers())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(T.panel)
    }
}

/// Departures-style board of everything open right now.
struct Board: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        // Needs you first, then newest to oldest by the time shown on each row.
        let rows = model.all.filter { $0.running || $0.needsYou }.sorted {
            let a = $0.needsYou, b = $1.needsYou
            return a != b ? a : BoardRow.lastActive($0) > BoardRow.lastActive($1)
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("OPEN SESSIONS").font(.mono(15, .bold)).kerning(3).foregroundColor(.gold).lineLimit(1).fixedSize()
                Spacer(minLength: 8)
                if model.focusHidden > 0 {
                    // Focus minimized something: the way back takes the clock's spot.
                    Button { model.windowsAction("showall", nil) } label: {
                        Text("Show all windows").font(.system(size: 12, weight: .semibold)).foregroundColor(Color(hex: "#111")).lineLimit(1).fixedSize()
                            .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(Color.gold))
                    }.buttonStyle(.plain).help("Bring back the \(model.focusHidden) window\(model.focusHidden == 1 ? "" : "s") Focus minimized")
                } else {
                    TimelineView(.everyMinute) { ctx in
                        Text(ctx.date.formatted(date: .omitted, time: .shortened)).font(.mono(15, .semibold)).foregroundColor(Color(hex: "#d8d8d8"))
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 18)
            if rows.isEmpty {
                Text("NOTHING OPEN RIGHT NOW. PICK A SESSION TO CONTINUE.").font(.mono(12.5, .semibold)).kerning(1).foregroundColor(Color(hex: "#8e8e93"))
                    .padding(20)
            }
            ForEach(rows) { s in BoardRow(s: s) }
        }
        .padding(.bottom, 8)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(hex: "#0d0d0f")!))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.06), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
    }
}

/// Text on the board that works like a link: underlines on hover.
struct BoardLink: View {
    let text: String, font: Font, color: Color
    var kerning: CGFloat = 0
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(text).font(font).kerning(kerning).foregroundColor(hover ? .gold : color).underline(hover).lineLimit(1)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(help)
    }
}

struct BoardRow: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    @State private var hover = false

    /// Days since anything happened: the last message, or Claude starting up in its window (so a session you just
    /// restored reads READY, not IDLE 3D).
    static func idleDays(_ s: SessionItem) -> Int {
        guard let u = [s.updated, s.liveSince].compactMap({ $0 }).max() else { return 0 }
        return Int(Date().timeIntervalSince(u) / 86400)
    }
    static func lastActive(_ s: SessionItem) -> Date { [s.updated, s.liveSince].compactMap { $0 }.max() ?? .distantPast }
    var status: (String, Color) {
        let grey = Color(hex: "#8e8e93")!
        if s.needsYou { return ("NEEDS YOU", Color(hex: "#ff6b57")!) }
        if s.working { return (s.workVerb.uppercased(), .gold) }
        // Otherwise just when it was last active ("3d ago"): more useful than READY on every row.
        return (relative(BoardRow.lastActive(s)).uppercased(), s.minimized ? grey : Color(hex: "#d8d8d8")!)
    }

    var body: some View {
        let (st, color) = status
        let focused = model.sessionInFocus(s.id)
        let dim = s.minimized && s.attention == nil && !s.working
        HStack(spacing: 12) {
            ProjectIcon(cwd: s.cwd, name: s.project, size: 24)
            VStack(alignment: .leading, spacing: 3) {
                // Session title: open its project with this session's details on the right.
                BoardLink(text: s.title.uppercased(), font: .mono(14, .bold), color: Color(hex: "#f2f2f2")!, kerning: 0.6,
                          help: "Open \(s.project) with this session’s details") {
                    model.query = ""; model.sidebar = .project(s.cwd); model.selection = s.id
                }
                // Project: open its page.
                BoardLink(text: s.project, font: .system(size: 11.5), color: Color(hex: "#8e8e93")!, help: "Open \(s.project)") {
                    model.query = ""; model.sidebar = .project(s.cwd); model.selection = nil
                }
            }
            Spacer(minLength: 8)
            if hover && (s.canFocus || focused) {
                FocusPill(on: focused, compact: true, help: focused ? "In focus. Click to minimize its window" : "Bring it to the front and minimize every other window") { model.toggleSessionFocus(s.id) }
            } else {
                Text(st).font(.mono(12, .bold)).kerning(1).foregroundColor(color).lineLimit(1)
            }
            if s.canFocus || (s.needsYou && s.attention?.tty != nil) {
                // Jump straight to its Terminal window.
                Button { model.focusWindow(s.id) } label: {
                    Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold))
                        .foregroundColor(hover ? Color(hex: "#111")! : Color(hex: "#8e8e93")!)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(hover ? Color(hex: "#3ddc84")! : Color.white.opacity(0.06)))
                }.buttonStyle(.plain).help("Go to its window")
            }
        }
        .opacity(dim ? 0.55 : 1)
        .padding(.horizontal, 20).padding(.vertical, 11)
        .background(hover ? Color.white.opacity(0.04) : .clear)
        .overlay(alignment: .leading) { if focused { Rectangle().fill(Color.gold).frame(width: 3) } }   // in focus: a quiet gold edge
        .overlay(Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1), alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture { if s.canFocus || (s.needsYou && s.attention?.tty != nil) { model.focusWindow(s.id) } else { model.selection = s.id } }
        .onHover { hover = $0 }
        .help(s.canFocus ? "Go to its window" : "Show details")
    }
}

// MARK: - Header (project, editable title, star)

struct DetailHeader: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    @State private var draft = ""
    @FocusState private var editing: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Button { model.sheet = .editProject(s.cwd) } label: { ProjectIcon(cwd: s.cwd, name: s.project, size: 44) }
                .buttonStyle(.plain).help("Rename or change the icon for \(s.project)")
            VStack(alignment: .leading, spacing: 4) {
                Flow(spacing: 8, lineSpacing: 4) {
                    Text(eyebrow).font(.system(size: 11, weight: .bold)).kerning(1.5).foregroundColor(T.muted)
                    if s.cwdExists {
                        Button { model.openFolder(s.cwd) } label: {
                            Label("OPEN FOLDER", systemImage: "folder").font(.system(size: 11, weight: .bold)).kerning(1)
                        }.buttonStyle(.plain).foregroundColor(T.muted).help(s.cwd)
                    }
                }
                HStack(alignment: .top, spacing: 4) {
                    TextField("", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 24, weight: .heavy)).kerning(-0.7)
                        .focused($editing)
                        .onSubmit { commit() }
                        .help("Click to rename (R)")
                    IconButton(icon: "pencil", help: "Rename this session (R)") { editing = true }
                }
                if editing { Text("Enter to save · Esc to cancel").font(.system(size: 11.5)).foregroundColor(T.muted) }
                if s.title != s.autoTitle && !s.autoTitle.isEmpty { Text("Originally “\(s.autoTitle)”").font(.system(size: 12.5)).foregroundColor(T.muted).lineLimit(2) }
            }
            Spacer(minLength: 0)
            Button { model.selection = nil } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(T.muted)
                    .frame(width: 28, height: 28).background(Circle().fill(T.panel2))
            }
            .buttonStyle(.plain).help("Close (Esc)")
        }
        .onAppear { draft = s.title }
        .onChange(of: s.title) { if !editing { draft = $0 } }
        .onChange(of: editing) { on in if !on { commit() } }
        .onChange(of: model.editingTitle) { if $0 { editing = true; model.editingTitle = false } }
        .onExitCommand { draft = s.title; editing = false }
    }
    var eyebrow: String {
        let par = Set(model.all.map(\.cwd)).filter { s.cwd.hasPrefix($0 + "/") }.max { $0.count < $1.count }
        let pn = par.flatMap { p in model.all.first { $0.cwd == p }?.project }
        return ((pn.map { $0 + " › " } ?? "") + s.project + " project" + (s.source == "desktop" ? " · Claude Desktop" : "")).uppercased()
    }
    func commit() {
        let v = draft.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if v != s.title { model.rename(s.id, to: v) }
        if v.isEmpty { draft = s.autoTitle }
    }
}

// MARK: - Live state, actions, questions

struct AttentionPanel: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem, a: Attention
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(s.shellAtHome ? "Your Terminal is asking \(a.label ?? "a question"). Answer here and the session comes back" : a.kind == "shell" ? "Your Terminal is asking \(a.label ?? "a question")" : "Claude is waiting for you").font(.system(size: 14.5, weight: .bold)).foregroundColor(T.attn)
            Text(a.text).font(.mono(12.5)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(T.panel))
            if a.kind == "shell" {
                AnswerButtons(options: a.options, risky: a.risky) { ans, rem in model.answerAttention(s, answer: ans, remember: rem) }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(T.attn.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(T.attn.opacity(0.35), lineWidth: 1))
    }
}

/// Answer buttons for the single-key options a question offers, plus whether to remember the answer.
struct AnswerButtons: View {
    let options: [String], risky: Bool
    let answer: (String, String) -> Void
    @State private var remember = "once"
    var body: some View {
        if risky {
            Text("This looks sensitive, so Clutch Lab won’t answer it. Answer it in the Terminal window and your session will continue.").font(.system(size: 12.5)).foregroundColor(T.muted)
        } else if options.isEmpty {
            Text("Answer it in the Terminal window and your session will continue.").font(.system(size: 12.5)).foregroundColor(T.muted)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                        PrimaryButton(label: "Answer \(o)", primary: i == 0) { answer(o, remember) }
                    }
                }
                HStack(spacing: 8) {
                    Text("Remember my answer:").font(.system(size: 12.5)).foregroundColor(T.muted)
                    Picker("", selection: $remember) {
                        Text("Just this time").tag("once"); Text("For this folder").tag("folder"); Text("For every session").tag("all")
                    }.labelsHidden().frame(width: 170)
                }
            }
        }
    }
}

struct LiveCard: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    var body: some View {
        let whereText = s.runningIn == "desktop" ? "in Claude Desktop" : s.canFocus ? "in a Terminal window" : "in another app"
        let c: Color = s.working ? .gold : T.live
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(c).frame(width: 9, height: 9).shadow(color: c.opacity(0.6), radius: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.working ? s.workVerb : "Waiting for you").font(.system(size: 14.5, weight: .bold))
                    Text(s.working ? "\(s.activityElapsed ?? "Working") \(whereText)" : "Live \(whereText)").font(.system(size: 12.5)).foregroundColor(T.muted)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(s.working ? Color.gold.opacity(0.10) : T.live.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(s.working ? Color.gold.opacity(0.35) : T.live.opacity(0.25), lineWidth: 1))
    }
}

struct BoxView: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem, box: DetailBox
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(box.title).font(.system(size: 14.5, weight: .bold))
            Text(box.message).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            if box.copied { Text("The resume command is copied, so you can also paste it into any terminal window yourself.").font(.system(size: 12)).foregroundColor(T.muted) }
            switch box.kind {
            case .question:
                AnswerButtons(options: box.options, risky: box.risky) { ans, rem in model.doResume(s.id, window: box.tty, answer: ans, remember: rem) }
                Text("Or answer in the Terminal window. Clutch Lab will notice and carry on.").font(.system(size: 12)).foregroundColor(T.muted)
            case .info:
                HStack { Quick(label: "Change in Settings") { model.box = nil; model.sheet = .settings }; Quick(label: "Got it") { model.box = nil } }
            case .problem:
                Quick(label: "Got it") { model.box = nil }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(box.kind == .problem ? T.attn.opacity(0.07) : T.panel2))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(box.kind == .problem ? T.attn.opacity(0.3) : T.line, lineWidth: 1))
    }
}

struct Note: View {
    enum Kind { case problem, info }
    let kind: Kind, title: String, text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 14, weight: .bold))
            Text(text).font(.system(size: 13)).foregroundColor(T.muted)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(kind == .problem ? T.attn.opacity(0.07) : T.panel2))
    }
}

// MARK: - Local preview + artifacts

struct SectionLabel: View {
    let text: String
    var body: some View { Text(text.uppercased()).font(.system(size: 11, weight: .bold)).kerning(1.5).foregroundColor(T.muted) }
}

struct LocalPreview: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    @State private var asked = false
    @State private var more = false
    var body: some View {
        let urls = s.urls
        let canAsk = (!urls.isEmpty || s.webProject) && s.running && s.runningIn != "desktop" && s.canFocus && !s.working && s.attention == nil && !urls.contains { $0.state == "running" }
        let running = urls.filter { $0.state == "running" }
        let main = running.isEmpty ? Array(urls.filter { $0.state == "off" }.prefix(1)) : running
        let top = main.isEmpty ? Array(urls.prefix(1)) : main
        let rest = urls.filter { !top.contains($0) }
        if !urls.isEmpty || canAsk {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Local preview")
                ForEach(top, id: \.self) { URLRow(u: $0) }
                if canAsk {
                    HStack {
                        Text(urls.isEmpty ? "No local preview running." : "Not running right now.").font(.system(size: 12.5)).foregroundColor(T.muted)
                        Spacer()
                        Quick(label: asked ? "✓ Asked. The link will show up here" : "Ask Claude to start it", icon: asked ? nil : "play.fill",
                              help: "Types a request into this session’s Claude: find the local link, start it if needed, and tell you the link") {
                            if !asked { asked = true; model.askPreview(s.id) }
                        }
                    }
                }
                if !rest.isEmpty {
                    DisclosureGroup(isExpanded: $more) { VStack(spacing: 6) { ForEach(rest, id: \.self) { URLRow(u: $0) } }.padding(.top, 6) } label: {
                        Text("Other addresses this session used (\(rest.count))").font(.system(size: 12.5)).foregroundColor(T.muted)
                    }
                }
            }
        }
    }
}

struct URLRow: View {
    @EnvironmentObject var model: AppModel
    let u: LocalURL
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(u.state == "running" ? T.live : u.state == "other" ? Color.gold : T.lineStrong).frame(width: 8, height: 8)
            Text(u.host).font(.mono(13, .semibold)).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            Text(u.state == "running" ? "running" : u.state == "other" ? "in use" : "off").font(.system(size: 12)).foregroundColor(T.muted).lineLimit(1)
            Spacer()
            if u.state == "running" { IconButton(icon: "arrow.up.right", help: "Open \(u.url)") { model.openLink(u.url) } }
            IconButton(icon: "doc.on.doc", help: "Copy \(u.url)") { model.copy(u.url) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 11).fill(T.panel2))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(T.line, lineWidth: 1))
        .help(u.state == "running" ? "Running now" : u.state == "other" ? "Another app (\(u.by.isEmpty ? "something else" : u.by)) is using this address now" : "Not running right now. Ask Claude to start it again")
    }
}

struct Artifacts: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    @State private var more = false
    var body: some View {
        if !s.artifacts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Artifacts")
                ForEach(s.artifacts.prefix(3), id: \.self) { ArtifactRow(a: $0) }
                if s.artifacts.count > 3 {
                    DisclosureGroup(isExpanded: $more) { VStack(spacing: 6) { ForEach(s.artifacts.dropFirst(3), id: \.self) { ArtifactRow(a: $0) } }.padding(.top, 6) } label: {
                        Text("\(s.artifacts.count - 3) more").font(.system(size: 12.5)).foregroundColor(T.muted)
                    }
                }
            }
        }
    }
}

struct ArtifactRow: View {
    @EnvironmentObject var model: AppModel
    let a: ArtifactLink
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.lefthalf.inset.filled").foregroundColor(T.ai)
            VStack(alignment: .leading, spacing: 2) {
                Button(a.title) { model.openLink(a.url) }.buttonStyle(.plain).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                if !a.desc.isEmpty { Text(a.desc).font(.system(size: 12)).foregroundColor(T.muted).lineLimit(1) }
            }
            Spacer()
            if a.versions > 1 { Text("v\(a.versions)").font(.mono(11, .semibold)).foregroundColor(T.muted).help("Published \(a.versions) times from this session") }
            IconButton(icon: "arrow.up.right", help: "Open on claude.ai") { model.openLink(a.url) }
            IconButton(icon: "doc.on.doc", help: "Copy link") { model.copy(a.url) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 11).fill(T.panel2))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(T.line, lineWidth: 1))
        .help(a.desc.isEmpty ? a.url : a.desc)
    }
}

// MARK: - Catch me up, facts, conversation, technical details

struct CatchUp: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    @State private var shimmer = false
    var body: some View {
        if (model.settings["catchMeUp"] as? Bool) ?? true {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "sparkle").font(.system(size: 12, weight: .bold)).foregroundColor(T.ai)
                    Text("Catch me up").font(.system(size: 13, weight: .bold)).foregroundColor(T.ai)
                    Spacer()
                    if s.summaryState == "ready", let at = s.summaryAt {
                        Text(relative(Date(timeIntervalSince1970: at))).font(.system(size: 11.5)).foregroundColor(T.muted).fixedSize().help("Written by Claude")
                    } else if s.summaryState == "pending" {
                        Text("Writing…").font(.system(size: 11.5)).foregroundColor(T.muted).fixedSize()
                    }
                    if s.summaryState != "pending" { IconButton(icon: "arrow.clockwise", help: s.summaryState == "error" ? "Try again" : "Write a fresh summary") { model.refreshSummary(s.id) } }
                }
                if s.summaryState == "ready" {
                    row("What it is", s.summaryAbout, bold: false)
                    row("Where you left off", s.summaryLeftOff, bold: false)
                    row("Next step", s.summaryNext, bold: true)
                } else if s.summaryState == "error" {
                    Text("Couldn’t write a summary right now. Claude Code may be signed out or offline. Tap ↻ to try again.").font(.system(size: 12.5)).foregroundColor(T.muted)
                } else {
                    ForEach([0.92, 0.78, 0.64], id: \.self) { w in
                        GeometryReader { g in RoundedRectangle(cornerRadius: 5).fill(T.ai.opacity(shimmer ? 0.16 : 0.07)).frame(width: g.size.width * w, height: 12) }.frame(height: 12)
                    }
                    .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { shimmer = true } }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(T.ai.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(T.ai.opacity(0.18), lineWidth: 1))
        }
    }
    func row(_ k: String, _ v: String?, bold: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(k.uppercased()).font(.system(size: 10.5, weight: .bold)).kerning(0.8).foregroundColor(T.muted)
            Text(v ?? "").font(.system(size: 13.5, weight: bold ? .semibold : .regular)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}

/// When, how much, since when: a small card, like the web version.
struct FactLine: View {
    let s: SessionItem
    var body: some View {
        HStack(spacing: 0) {
            fact("Last worked on", friendlyDay(s.updated)).frame(maxWidth: .infinity, alignment: .leading)
            divider
            fact("Messages", "\(s.userTurns)").fixedSize()
            if let st = s.started { divider; fact("Started", st.formatted(.dateTime.month(.abbreviated).day())).fixedSize() }
        }
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14).fill(T.panel2))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(T.line, lineWidth: 1))
    }
    var divider: some View { Rectangle().fill(T.line).frame(width: 1, height: 30) }
    func fact(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(k.uppercased()).font(.system(size: 10, weight: .bold)).kerning(0.8).foregroundColor(T.muted).lineLimit(1)
            Text(v).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 14)
    }
}

struct Conversation: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    var body: some View {
        let msgs = model.messagesCache
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Recent conversation")
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if msgs.isEmpty { Text("No messages.").foregroundColor(T.muted) }
                        ForEach(msgs.indices, id: \.self) { i in
                            MessageBubble(role: msgs[i]["role"] as? String ?? "", text: (msgs[i]["text"] as? String ?? "").prefixChars(1500)).id(i)
                        }
                    }
                    .padding(10)
                }
                .frame(height: 420)
                .background(RoundedRectangle(cornerRadius: 14).fill(T.panel2.opacity(0.5)))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(T.line, lineWidth: 1))
                .onAppear { proxy.scrollTo(msgs.count - 1, anchor: .bottom) }
                .onChange(of: msgs.count) { n in proxy.scrollTo(n - 1, anchor: .bottom) }
            }
        }
    }
}

struct MessageBubble: View {
    let role: String, text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(role == "user" ? "YOU" : "CLAUDE").font(.system(size: 10.5, weight: .bold)).kerning(1).foregroundColor(T.muted)
            Text(role == "user" ? AttributedString(text) : markdown(text)).font(.system(size: 13)).lineLimit(16).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(role == "user" ? Color.gold.opacity(0.14) : T.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(role == "user" ? .clear : T.line, lineWidth: 1))
    }
}

struct TechDetails: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    @State private var open = false
    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            let cmd = model.resumeCommand(for: s.id)
            VStack(alignment: .leading, spacing: 10) {
                fact("Folder on your Mac") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.cwd).font(.mono(12)).textSelection(.enabled)
                        if s.cwdExists {
                            HStack(spacing: 10) {
                                Button("Show in Finder") { model.openFolder(s.cwd) }.buttonStyle(.link)
                                Button("Copy path") { model.copy(s.cwd) }.buttonStyle(.link)
                            }.font(.system(size: 12))
                        } else { Text("(not found)").font(.system(size: 12)).foregroundColor(T.muted) }
                    }
                }
                if let b = s.branch, b != "HEAD", !b.isEmpty { fact("Git branch") { Text(b).font(.mono(12)) } }
                fact("Session ID") { Text(s.id).font(.mono(12)).textSelection(.enabled) }
                if let c = s.cost, c > 0 { fact("API cost") { Text(String(format: "$%.2f", c)).font(.mono(12)) } }
                Text(cmd).font(.mono(12)).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(T.panel2))
                HStack {
                    Quick(label: "Copy command", icon: "doc.on.doc") { model.copy(cmd, "Command copied") }
                    Spacer()
                }
                HStack(spacing: 4) {
                    Text((model.settings["keepFullHistory"] as? Bool) ?? true ? "Opens without auto-compacting (keeps the full conversation)." : "May auto-compact when reopened.")
                    Button("Settings") { model.sheet = .settings }.buttonStyle(.link)
                }.font(.system(size: 12)).foregroundColor(T.muted)
            }
            .padding(.top, 10)
        } label: {
            Text("Technical details").font(.system(size: 13, weight: .semibold)).foregroundColor(T.muted)
        }
    }
    func fact<V: View>(_ k: String, @ViewBuilder _ v: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(k.uppercased()).font(.system(size: 10.5, weight: .bold)).kerning(0.8).foregroundColor(T.muted)
            v()
        }
    }
}
