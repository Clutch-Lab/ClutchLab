import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Sparkle

// MARK: - App

struct ClutchApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var license = License.shared
    @AppStorage("menuBar") private var menuBar = true
    init() {
        _ = AppUpdater.controller   // starts Sparkle's daily update check at launch
        DispatchQueue.main.async { Install.checkAtLaunch() }   // opened from the installer? offer to move it first
    }

    var body: some Scene {
        WindowGroup("Clutch Lab", id: "main") {
            RootView()
                .environmentObject(model)
                .onAppear { model.start() }
                .frame(minWidth: 1020, minHeight: 680)
                .task { await license.refreshIfDue() }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) { Button("Check for Updates…") { AppUpdater.check() } }
            CommandGroup(replacing: .appSettings) { Button("Settings…") { model.sheet = .settings }.keyboardShortcut(",") }
            CommandGroup(after: .sidebar) {
                Button("Refresh Sessions") { model.reindex() }.keyboardShortcut("r")
                Divider()
                Picker("Appearance", selection: $model.appearance) {
                    Text("Light").tag("light"); Text("Dark").tag("dark"); Text("Match my Mac").tag("system")
                }
            }
            CommandGroup(replacing: .help) {
                Button("Shortcuts & Badges") { model.sheet = .help }.keyboardShortcut("/", modifiers: [.command, .shift])
                Button("Welcome & Permissions…") { model.sheet = .welcome }
            }
        }
        // The main window comes first so it opens at launch; the menu bar icon is extra.
        MenuBarExtra(isInserted: $menuBar) {
            MenuBarPanel().environmentObject(model).onAppear { model.start() }
        } label: {
            MenuBarLabel().environmentObject(model).onAppear { model.start() }
        }
        .menuBarExtraStyle(.window)
    }
}

/// The web design's colors, as native colors that switch with light/dark.
enum T {
    static func dyn(_ light: String, _ dark: String) -> Color {
        let l = NSColor(Color(hex: light)!), d = NSColor(Color(hex: dark)!)
        return Color(nsColor: NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l })
    }
    static let bg = dyn("#f4f2ee", "#0c0c0d")
    static let panel = dyn("#ffffff", "#151516")
    static let panel2 = dyn("#f3f1ec", "#1c1c1e")
    static let line = dyn("#e4e0d8", "#262628")
    static let lineStrong = dyn("#cfc9bd", "#3a3a3d")
    static let text = dyn("#121212", "#f5f5f4")
    static let muted = dyn("#77726a", "#8e8e93")
    static let sign = dyn("#111111", "#000000")
    static let accent = dyn("#111111", "#ffffff")
    static let accentInk = dyn("#ffffff", "#0c0c0d")
    static let ai = dyn("#7c4dff", "#a78bfa")
    static let live = Color(hex: "#00933c")!
    static let attn = dyn("#d93a26", "#ff7a66")
    static let term = dyn("#0b7a8a", "#4fd1e6")
    static let desk = dyn("#6e5bd6", "#a99bff")
    static let hit = dyn("#ffe68a", "#6b5313")
    static let goldText = dyn("#9a6b00", "#e8b33a")
}

extension Font {
    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font { .system(size: size, weight: weight) }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        GeometryReader { g in
        let narrow = g.size.width < 1320
        VStack(spacing: 0) {
            SignHeader()
            ReadyStrip()
            HStack(spacing: 0) {
                SidebarView().frame(width: narrow ? 220 : 252)
                Rectangle().fill(T.line).frame(width: 1)
                Group {
                    if model.sidebar == .activity && model.query.isEmpty { ActivityView() } else { SessionListView() }
                }
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(T.line).frame(width: 1)
                DetailView().frame(width: min(440, max(340, g.size.width * 0.3)))
            }
            .background(T.bg)
        }
        }
        .foregroundColor(T.text)
        .ignoresSafeArea()
        .overlay(alignment: .bottom) { ToastView().padding(.bottom, 26) }
        .sheet(item: $model.sheet) { s in SheetHost(sheet: s).environmentObject(model) }
    }
}

// MARK: - Getting ready bar
/// Shown right under the header until sessions are counted and Terminal windows are checked, then "Ready" for a
/// moment. An empty spot (no Restore banner, no sessions) should never look like "nothing there" while we're still looking.
struct ReadyStrip: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Group {
            if Install.fromInstaller { installer }
            else if model.terminalWatched, let p = model.terminalProblem, model.terminalChecked { problem(p) }
            else if !model.ready { getting }
            else if model.justReady { done }
        }
        .animation(.easeInOut(duration: 0.25), value: model.ready)
        .animation(.easeInOut(duration: 0.25), value: model.justReady)
    }

    var sessionsDone: Bool { model.firstPassDone && model.loadProgress == nil }
    var sessionsText: String {
        if sessionsDone { return "\(model.all.count.formatted()) session\(model.all.count == 1 ? "" : "s") found" }
        if let p = model.loadProgress { return "Reading your sessions · \(p.done.formatted()) of \(p.total.formatted())" }
        return "Finding your sessions"
    }
    var terminalText: String {
        let n = model.terminalWindows
        if model.terminalChecked { return n == 0 ? "No Terminal windows open" : "\(n) Terminal window\(n == 1 ? "" : "s") checked" }
        return n > 0 ? "Checking your \(n) Terminal window\(n == 1 ? "" : "s") for sessions to restore" : "Checking your Terminal windows for sessions to restore"
    }

    var getting: some View {
        bar(T.panel2) {
            ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 18, height: 18)
            Text("Getting ready…").font(.system(size: 13, weight: .bold))
            step(sessionsDone, sessionsText)
            if model.terminalWatched { step(model.terminalChecked, terminalText) }
            Spacer(minLength: 8)
            Text("Hang tight, Restore and Live show up once this is done.").font(.system(size: 12)).foregroundColor(T.muted).lineLimit(1)
        }
    }

    var done: some View {
        bar(T.live.opacity(0.12)) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold)).foregroundColor(T.live)
            Text("Ready.").font(.system(size: 13, weight: .bold))
            Text(model.terminalWatched ? "\(sessionsText), \(terminalText.lowercased())." : "\(sessionsText).").font(.system(size: 12.5)).foregroundColor(T.muted)
            Spacer(minLength: 8)
        }
    }

    var installer: some View {
        bar(T.attn.opacity(0.10)) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13, weight: .semibold)).foregroundColor(T.attn)
            VStack(alignment: .leading, spacing: 1) {
                Text("Clutch Lab is running from the installer").font(.system(size: 13, weight: .bold))
                Text("It will disappear when you restart or eject the installer. Move it to Applications to keep it. Your sessions are safe either way.")
                    .font(.system(size: 12)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            PrimaryButton(label: "Move to Applications") { Install.move() }
        }
    }

    func problem(_ p: String) -> some View {
        bar(T.attn.opacity(0.10)) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13, weight: .semibold)).foregroundColor(T.attn)
            VStack(alignment: .leading, spacing: 1) {
                Text("Couldn’t check your Terminal windows for sessions to restore").font(.system(size: 13, weight: .bold))
                Text(p).font(.system(size: 12)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if model.terminalChecking { ProgressView().controlSize(.small).scaleEffect(0.8) }
            else { Quick(label: "Try again", icon: "arrow.clockwise") { model.recheckTerminal() } }
        }
    }

    func step(_ ok: Bool, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dotted").font(.system(size: 11.5, weight: .semibold)).foregroundColor(ok ? T.live : T.muted)
            Text(text).font(.system(size: 12.5)).foregroundColor(ok ? T.text : T.muted).lineLimit(1)
        }
    }

    func bar<C: View>(_ fill: Color, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 12) { c() }
            .padding(.horizontal, 18).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill)
            .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Header

struct SignHeader: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var searching: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 18) {
            Wordmark().padding(.leading, 78)   // room for the window's traffic lights
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundColor(Color(hex: "#8e8e93"))
                TextField("", text: $model.query)
                    .overlay(alignment: .leading) {
                        if model.query.isEmpty {
                            Text("Where to? Try “speaker research last week”").font(.system(size: 15, weight: .medium)).foregroundColor(Color(hex: "#8e8e93")).allowsHitTesting(false)
                        }
                    }
                    .textFieldStyle(.plain).font(.system(size: 15, weight: .medium)).foregroundColor(.white)
                    .focused($searching)
                if model.query.isEmpty {
                    Text("⌘K").font(.mono(11, .semibold)).foregroundColor(Color(hex: "#aeaeb2"))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: "#2c2c2e")!))
                } else {
                    Button("✕ Clear") { model.query = ""; searching = false }.buttonStyle(SignChip()).help("Clear search (Esc)")
                }
            }
            .padding(.horizontal, 14).frame(height: 44).frame(maxWidth: 720)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: searching ? "#232325" : "#1c1c1e")!))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(searching ? Color.gold : Color(hex: "#2c2c2e")!, lineWidth: 1))
            .shadow(color: searching ? Color.gold.opacity(0.25) : .clear, radius: 5)
            .background(Button("") { searching = true }.keyboardShortcut("k").opacity(0))
            .onChange(of: searching) { model.searchFocused = $0 }
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                SignButton(icon: "questionmark.circle", help: "Shortcuts & what the badges mean (?)") { model.sheet = .help }
                SignButton(icon: "gearshape", help: "Settings (⌘,)") { model.sheet = .settings }
                SignButton(icon: scheme == .dark ? "sun.max" : "moon", help: "Day / night") { model.appearance = scheme == .dark ? "light" : "dark" }
                SignButton(icon: "arrow.clockwise", help: "Re-scan sessions (⌘R)") { model.reindex() }
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 72)
        .background(T.sign)
    }
}

struct SignButton: View {
    let icon: String, help: String, action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .foregroundColor(hover ? .white : Color(hex: "#aeaeb2"))
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: "#1c1c1e")!))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(hex: hover ? "#48484a" : "#2c2c2e")!, lineWidth: 1))
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(help)
    }
}

struct SignChip: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold)).foregroundColor(Color(hex: "#e5e5ea"))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: configuration.isPressed ? "#3a3a3c" : "#2c2c2e")!))
    }
}

struct Wordmark: View {
    var size: CGFloat = 36
    var body: some View {
        HStack(spacing: 12) {
            AppMark(size: size)
            (Text("CLUTCH").font(.system(size: size * 0.61, weight: .black)) + Text(" lab").font(.system(size: size * 0.69, weight: .regular, design: .serif).italic()))
                .foregroundColor(.white)
        }
    }
}

/// The cobalt C·l icon, drawn natively.
struct AppMark: View {
    var size: CGFloat
    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(Color.cobalt)
            HStack(alignment: .lastTextBaseline, spacing: -size * 0.04) {
                Text("C").font(.system(size: size * 0.66, weight: .black)).foregroundColor(.white)
                Text("l").font(.system(size: size * 0.72, design: .serif).italic()).foregroundColor(Color(hex: "#c9d1ff"))
            }
            .padding(.leading, size * 0.13)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Shared bits

/// Lays children out left to right, wrapping onto new lines (like CSS flex-wrap).
struct Flow: Layout {
    var spacing: CGFloat = 10, lineSpacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { y += lineH + lineSpacing; x = 0; lineH = 0 }
            x += sz.width + spacing; lineH = max(lineH, sz.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + lineH)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, lineH: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > b.minX && x + sz.width > b.maxX { y += lineH + lineSpacing; x = b.minX; lineH = 0 }
            v.place(at: CGPoint(x: x, y: y + 0), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; lineH = max(lineH, sz.height)
        }
    }
}

struct ProjectIcon: View {
    @EnvironmentObject var model: AppModel
    let cwd: String, name: String, size: CGFloat
    var override: String? = nil, emojiOverride: String?? = nil, logoOverride: NSImage?? = nil
    var body: some View {
        let i = model.icon(for: cwd, name: name, override: override)
        let emoji = emojiOverride ?? i.emoji
        if let logo = logoOverride ?? model.logo(for: cwd) {
            Image(nsImage: logo).resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).stroke(Color.black.opacity(0.08), lineWidth: 0.5))
        } else if let e = emoji, !e.isEmpty {
            Text(e).font(.system(size: size * 0.78)).frame(width: size, height: size)
        } else {
            Text(i.letter)
                .font(.system(size: size * 0.5, weight: .heavy))
                .foregroundColor(i.ink)
                .frame(width: size, height: size)
                .background(Circle().fill(i.color))
        }
    }
}

/// Your avatar: your photo, else your chosen emoji, else your initial. Set in Settings or the share dialog.
struct Avatar: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("card.name") private var name = ""
    @AppStorage("card.avatar") private var emoji = ""
    let size: CGFloat
    var body: some View {
        ZStack {
            if let p = model.photo { Image(nsImage: p).resizable().interpolation(.high).scaledToFill() }
            else {
                Color.gold
                if !emoji.isEmpty { Text(emoji).font(.system(size: size * 0.5)) }
                else if let c = name.first(where: { $0.isLetter }) { Text(String(c).uppercased()).font(.system(size: size * 0.45, weight: .heavy)).foregroundColor(Color(hex: "#111")) }
                else { Image(systemName: "person.fill").font(.system(size: size * 0.45)).foregroundColor(Color(hex: "#111")) }
            }
        }
        .frame(width: size, height: size).clipShape(Circle())
    }
}

struct Quick: View {
    let label: String
    var icon: String? = nil
    var style: Style = .plain
    var help: String = ""
    let action: () -> Void
    enum Style { case plain, go, attn, on }
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
                Text(label).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundColor(fg)
            .background(RoundedRectangle(cornerRadius: 8).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(help)
    }
    var fg: Color { switch style { case .go, .attn: return .white; case .on: return T.accentInk; case .plain: return T.text } }
    var bg: Color {
        switch style {
        case .go: return T.live.opacity(hover ? 0.85 : 1)
        case .attn: return T.attn.opacity(hover ? 0.85 : 1)
        case .on: return T.accent
        case .plain: return hover ? T.panel2 : T.panel
        }
    }
    var border: Color { style == .plain ? (hover ? T.lineStrong : T.line) : .clear }
}

struct PrimaryButton: View {
    let label: String
    var icon: String? = nil
    var primary = true
    var disabled = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)) }
                Text(label).font(.system(size: 14, weight: .semibold))
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .foregroundColor(primary ? T.accentInk : T.text)
            .background(RoundedRectangle(cornerRadius: 11).fill(primary ? T.accent.opacity(hover ? 0.86 : 1) : (hover ? T.panel2 : T.panel)))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(primary ? .clear : T.lineStrong, lineWidth: 1))
            .opacity(disabled ? 0.45 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(disabled).onHover { hover = $0 }
    }
}

struct Badge: View {
    enum Kind { case live, working, term, desk, attn, home, urlOn, url, handle }
    let kind: Kind, text: String
    var body: some View {
        HStack(spacing: 5) {
            if kind == .live || kind == .urlOn { Circle().fill(fg).frame(width: 6, height: 6) }
            if kind == .working { WorkingDots() }
            if kind == .term { Image(systemName: "chevron.right").font(.system(size: 8, weight: .heavy)) }
            if kind == .desk { Image(systemName: "display").font(.system(size: 9, weight: .bold)) }
            let plain = kind == .url || kind == .urlOn || kind == .handle
            Text(plain ? text : text.uppercased())
                .font(plain ? .mono(11, .semibold) : .system(size: 10.5, weight: .bold))
                .kerning(plain ? 0 : 1).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .foregroundColor(fg).background(Capsule().fill(bg))
    }
    var fg: Color {
        switch kind {
        case .live, .urlOn: return T.live; case .working: return Color(hex: "#111")!; case .term: return T.term; case .desk: return T.desk
        case .attn: return .white; case .home: return Color(hex: "#9a6b00")!; case .url: return T.muted; case .handle: return T.ai
        }
    }
    var bg: Color {
        switch kind {
        case .live, .urlOn: return T.live.opacity(0.1); case .working: return .gold; case .term: return Color(hex: "#00add0")!.opacity(0.12)
        case .desk: return Color(hex: "#6e5bd6")!.opacity(0.12); case .attn: return T.attn; case .home: return Color.gold.opacity(0.18); case .url: return T.panel2; case .handle: return T.ai.opacity(0.1)
        }
    }
}

/// Session status, quietly: a colored dot (or Claude's three working dots) and a word. No pill.
struct StatusLabel: View {
    let s: SessionItem
    var body: some View {
        if let a = s.attention, s.needsYou { dot(T.attn, "Needs you").help(a.text) }
        else if s.working {
            HStack(spacing: 6) {
                WorkingDots(color: .gold)
                Text(s.workVerb).font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.goldText)
            }
            .frame(height: 22).fixedSize()
            .help("Claude is working on this right now" + (s.activityElapsed.map { " · \($0)" } ?? ""))
        }
        else if s.running { dot(T.live, "Live").help("Live in a \(s.runningIn == "desktop" ? "Claude Desktop" : "Terminal") window, waiting for you") }
        else if s.hasHome { dot(T.goldText, "Window waiting", hollow: true).help("Its Terminal window came back after a restart. Restore picks the session back up there") }
    }
    func dot(_ c: Color, _ text: String, hollow: Bool = false) -> some View {
        HStack(spacing: 6) {
            Circle().strokeBorder(c, lineWidth: hollow ? 1.5 : 0).background(Circle().fill(hollow ? .clear : c)).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundColor(c)
        }
        .frame(height: 22).fixedSize()
    }
}

/// The three chasing dots for "Composing…".
struct WorkingDots: View {
    var color: Color = Color(hex: "#111")!
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.33)) { ctx in
            let phase = Int(ctx.date.timeIntervalSinceReferenceDate / 0.33) % 3
            HStack(spacing: 2.5) {
                ForEach(0..<3) { i in Circle().fill(color).frame(width: 4.5, height: 4.5).opacity(phase == i ? 1 : 0.3) }
            }
        }
    }
}

/// Station-sign plate with a rule and a count, e.g. TODAY ——— 3
struct Plate: View {
    let label: String
    var count: Int? = nil
    var star = false
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                if star { Image(systemName: "star.fill").font(.system(size: 9.5, weight: .bold)).foregroundColor(.gold) }
                Text(label.uppercased()).font(.system(size: 12, weight: .heavy)).kerning(0.8).foregroundColor(.white).lineLimit(1)
            }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 4).fill(T.sign))
            Rectangle().fill(T.line).frame(height: 1)
            if let count { Text("\(count)").font(.mono(12, .semibold)).foregroundColor(T.muted) }
        }
        .padding(.top, 14).padding(.bottom, 6)
    }
}

/// Highlights search words inside text.
func highlighted(_ text: String, _ terms: [String]) -> AttributedString {
    var a = AttributedString(text)
    let lower = text.lowercased()
    for t in terms where t.count >= 2 {
        var from = lower.startIndex
        while from < lower.endIndex, let r = Search.wordRange(lower, t.lowercased(), from: from) {
            if let lo = AttributedString.Index(r.lowerBound, within: a), let hi = AttributedString.Index(r.upperBound, within: a) {
                a[lo..<hi].backgroundColor = T.hit
            }
            from = r.upperBound
        }
    }
    return a
}

/// Claude's replies: **bold**, `code`, # headings. Links are shown as plain text.
func markdown(_ text: String) -> AttributedString {
    let pre = text.replacingOccurrences(of: "(?m)^#{1,4} (.+)$", with: "**$1**", options: .regularExpression)
    if var a = try? AttributedString(markdown: pre, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)) {
        for run in a.runs where run.link != nil { a[run.range].link = nil }
        return a
    }
    return AttributedString(text)
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let tree = model.tree
        VStack(spacing: 0) {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                NavRow(item: .all, title: "All sessions") { Image(systemName: "rectangle.stack") }.background(OverlayScrollers())
                NavRow(item: .attention, title: "Needs attention", alert: true) { Image(systemName: "exclamationmark.circle") }
                NavRow(item: .favorites, title: "Favorites") { Image(systemName: "star.fill").foregroundColor(.gold) }
                NavRow(item: .live, title: "Live now") { Circle().fill(T.live).frame(width: 8, height: 8) }
                NavRow(item: .terminal, title: "Terminal") { Image(systemName: "terminal") }
                NavRow(item: .desktop, title: "Claude Desktop") { Image(systemName: "desktopcomputer") }
                if model.count(.automated) > 0 { NavRow(item: .automated, title: "Automated") { Image(systemName: "gearshape.2") } }
                NavRow(item: .activity, title: "Your activity", share: true) { Image(systemName: "square.grid.3x3") }
                let pins = tree.filter(\.pinned)
                if !pins.isEmpty {
                    SideHeading(text: "Pinned")
                    ForEach(pins) { ProjectRow(row: $0) }
                }
                SideHeading(text: "Projects")
                ForEach(tree.filter { !$0.pinned }) { ProjectRow(row: $0) }
            }
            .padding(.horizontal, 12).padding(.top, 18).padding(.bottom, 30)
        }
        // pinned to the bottom-left corner; the list scrolls above it
        SupporterFooter()
        }
    }
}

struct SideHeading: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .bold)).kerning(1.5).foregroundColor(T.muted)
            .padding(.leading, 12).padding(.top, 22).padding(.bottom, 8)
    }
}

struct NavRow<Icon: View>: View {
    @EnvironmentObject var model: AppModel
    let item: SidebarItem, title: String
    var alert = false, share = false
    @ViewBuilder var icon: () -> Icon
    @State private var hover = false
    var body: some View {
        let on = model.sidebar == item && model.query.isEmpty
        let n = model.count(item)
        HStack(spacing: 10) {
            icon().frame(width: 26).foregroundColor(on ? T.text : T.muted)
            Text(title).font(.system(size: 14.5, weight: on ? .semibold : .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if share {
                Button { model.sheet = .share(nil) } label: {
                    Image(systemName: "arrowshape.turn.up.right").font(.system(size: 12, weight: .bold))
                        .foregroundColor(Color(hex: "#9a6b00")).frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.gold.opacity(0.16)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gold.opacity(0.4), lineWidth: 1))
                }.buttonStyle(.plain).help("Share your activity card")
            } else {
                Text("\(n)").font(.mono(12, .semibold)).foregroundColor(alert && n > 0 ? T.attn : T.muted)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, share ? 5 : 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(on ? T.panel : (hover ? T.panel2 : .clear)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? T.line : .clear, lineWidth: 1))
        .shadow(color: on ? .black.opacity(0.05) : .clear, radius: 1, y: 1)
        .contentShape(Rectangle())
        .onTapGesture { model.query = ""; model.sidebar = item }
        .onHover { hover = $0 }
    }
}

struct ProjectRow: View {
    @EnvironmentObject var model: AppModel
    let row: TreeRow
    @State private var hover = false
    var body: some View {
        let item: SidebarItem = row.group ? .group(row.path) : .project(row.path)
        let on = model.sidebar == item && model.query.isEmpty
        HStack(spacing: 8) {
            if row.group { Image(systemName: "folder").font(.system(size: 13, weight: .semibold)).foregroundColor(on ? T.text : T.muted).frame(width: 22) }
            else { ProjectIcon(cwd: row.path, name: row.name, size: row.depth > 0 ? 20 : 22) }
            Text(row.name).font(.system(size: row.depth > 0 ? 13.5 : 14.5, weight: on || row.group ? .semibold : .medium)).lineLimit(1).truncationMode(.tail)
            if !row.fold.isEmpty {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy)).foregroundColor(T.muted)
                    .rotationEffect(.degrees(row.fold == "shut" ? -90 : 0))
                    .frame(width: 18, height: 18).contentShape(Rectangle())
                    .onTapGesture { if model.folded.contains(row.path) { model.folded.remove(row.path) } else { model.folded.insert(row.path) } }
                    .help(row.fold == "shut" ? "Show what’s inside" : "Hide what’s inside")
            }
            Spacer(minLength: 2)
            if model.inFocus(row.path) {
                FocusPill(on: true, compact: true, iconOnly: true, help: "\(row.name) is in focus. Click to minimize its windows") { model.toggleFocus(row.path) }
            } else if hover && (model.hasOpenWindows(row.path) || row.group) {
                FocusPill(on: false, compact: true, help: "Show \(row.name)’s open sessions and minimize every other window") { model.toggleFocus(row.path) }
            }
            if hover && !row.group {
                IconButton(icon: "pencil", help: "Rename or choose an emoji (display only)") { model.sheet = .editProject(row.path) }
                IconButton(icon: row.pinned ? "pin.fill" : "pin", help: row.pinned ? "Unpin" : "Pin to top") { model.togglePin(row.path) }
            } else {
                Text("\(row.count)").font(.mono(12, .semibold)).foregroundColor(T.muted)
            }
        }
        .padding(.leading, 10 + CGFloat(min(row.depth, 3)) * 16).padding(.trailing, 10).padding(.vertical, row.depth > 0 ? 5 : 7)
        .frame(minHeight: 34)
        .background(RoundedRectangle(cornerRadius: 10).fill(on ? T.panel : (hover ? T.panel2 : .clear)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? T.line : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { model.query = ""; model.sidebar = item }
        .onHover { hover = $0 }
        .contextMenu {
            Button(model.inFocus(row.path) ? "Take Out of Focus" : model.focus.isEmpty ? "Focus on \(row.name)" : "Add \(row.name) to Focus") { model.toggleFocus(row.path) }
            Button("Minimize Its Windows") { model.windowsAction("minimize", row.path) }
            if !row.group { Divider(); Button("Edit Project…") { model.sheet = .editProject(row.path) } }
        }
        .help(row.group ? "Folder on your Mac: \(row.path)" : row.path)
    }
}

/// Thin, see-through scroll bars that only show while scrolling (macOS's "overlay" style), even when the Mac is set
/// to always show scroll bars. Attach to something inside a ScrollView.
struct OverlayScrollers: NSViewRepresentable {
    final class Probe: NSView {
        private var token: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            if token == nil {
                token = NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                    DispatchQueue.main.async { self?.apply() }
                }
            }
        }
        func apply() {
            guard let sv = enclosingScrollView else { return }
            sv.scrollerStyle = .overlay
            sv.drawsBackground = false
        }
        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) { DispatchQueue.main.async { v.apply() } }
}

struct IconButton: View {
    let icon: String, help: String, action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundColor(hover ? T.text : T.muted)
                .frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6).fill(hover ? T.panel : .clear))
        }.buttonStyle(.plain).onHover { hover = $0 }.help(help)
    }
}

// MARK: - Session list

struct SessionListView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let list = model.visible
        // Your sessions as cards; automated runs folded into one card per job, after them.
        let mine = model.sidebar == .automated ? [] : list.filter { !$0.automated }
        let jobs = AutomatedJob.group(list.filter(\.automated))
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ListToolbar().background(OverlayScrollers())
                    if !model.query.isEmpty { SearchHead(count: mine.count + jobs.count) }
                    else {
                        ViewActions()
                        if model.restorable > 0 { RestoreBanner() }
                    }
                    if !model.loaded {
                        LoadingSessions().padding(.top, 70)
                    } else if list.isEmpty {
                        EmptyState()
                    } else if model.sidebar == .automated {
                        AutomatedIntro()
                        ForEach(jobs) { j in JobCard(job: j) }
                    } else if !model.query.isEmpty || model.sortMode != "recent" {
                        ForEach(mine) { s in SessionCard(s: s).id(s.id) }
                        jobSection(jobs)
                    } else {
                        let favs = model.sidebar == .all ? mine.filter(\.favorite) : []
                        if !favs.isEmpty {
                            Plate(label: "Favorites", count: favs.count, star: true)
                            ForEach(favs) { s in SessionCard(s: s).id(s.id) }
                        }
                        ForEach(groups(mine.filter { !favs.contains($0) }), id: \.0) { g in
                            Plate(label: g.0, count: g.1.count)
                            ForEach(g.1) { s in SessionCard(s: s).id(s.id) }
                        }
                        jobSection(jobs)
                    }
                }
                .padding(.horizontal, 26).padding(.bottom, 60)
            }
            .onChange(of: model.selection) { id in if let id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) } } }
        }
    }

    @ViewBuilder func jobSection(_ jobs: [AutomatedJob]) -> some View {
        if !jobs.isEmpty {
            Plate(label: "Automated", count: jobs.count)
            ForEach(jobs) { j in JobCard(job: j) }
        }
    }

    func groups(_ list: [SessionItem]) -> [(String, [SessionItem])] {
        var out: [(String, [SessionItem])] = []
        for s in list {
            let b = bucket(s.updated)
            if out.last?.0 == b { out[out.count - 1].1.append(s) } else { out.append((b, [s])) }
        }
        return out
    }
}

struct ListToolbar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 10) {
            switch model.sidebar {
            case .project(let c):
                let name = model.all.first { $0.cwd == c }?.project ?? Names.project(c)
                ProjectIcon(cwd: c, name: name, size: 26)
                Text(name).font(.display(19, .heavy)).kerning(-0.4).lineLimit(1)
                IconButton(icon: "pencil", help: "Rename, recolor or change the icon (display only)") { model.sheet = .editProject(c) }
            case .group(let g):
                Image(systemName: "folder").foregroundColor(T.muted)
                Text(Names.folder(g)).font(.display(19, .heavy)).kerning(-0.4).lineLimit(1)
            default:
                Text(model.query.isEmpty ? title : "Search").font(.display(19, .heavy)).kerning(-0.4)
            }
            Spacer()
            if model.query.isEmpty {
                if model.sortMode == "custom" { Text("Drag ⠿ to reorder").font(.system(size: 12)).foregroundColor(T.muted) }
                Segmented(options: [("recent", "Recent"), ("name", "Name"), ("custom", "My order")], value: model.sortMode) { model.setSort($0) }
            }
        }
        .padding(.top, 16).padding(.bottom, 4)
    }
    var title: String {
        switch model.sidebar {
        case .attention: return "Needs attention"; case .favorites: return "Favorites"; case .live: return "Live now"
        case .terminal: return "Terminal"; case .desktop: return "Claude Desktop"; case .automated: return "Automated"; default: return "All sessions"
        }
    }
}

/// Runs of one scheduled job or script: same folder, same opening prompt.
struct AutomatedJob: Identifiable {
    let id: String, runs: [SessionItem]
    var latest: SessionItem { runs[0] }
    static func key(_ s: SessionItem) -> String { s.cwd + "\u{1f}" + String(s.autoTitle.prefix(80)) }
    static func group(_ list: [SessionItem]) -> [AutomatedJob] {
        var order: [String] = [], by: [String: [SessionItem]] = [:]
        for s in list.sorted(by: { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }) {
            let k = key(s)
            if by[k] == nil { order.append(k) }
            by[k, default: []].append(s)
        }
        return order.map { AutomatedJob(id: $0, runs: by[$0]!) }
    }
}

struct AutomatedIntro: View {
    var body: some View {
        Text("Sessions started by a schedule or a script (like claude -p), not by you. They’re kept here so your lists, activity and share cards only show your own work.")
            .font(.system(size: 13)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
    }
}

/// One card per job instead of one per run; open it to see the runs.
struct JobCard: View {
    let job: AutomatedJob
    @State private var open = false
    @State private var showAll = false
    @State private var hover = false
    var body: some View {
        let s = job.latest, n = job.runs.count
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(alignment: .top, spacing: 14) {
                    ProjectIcon(cwd: s.cwd, name: s.project, size: 26).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(s.title).font(.system(size: 15.5, weight: .semibold)).kerning(-0.2).lineLimit(1)
                        HStack(spacing: 12) {
                            Label("\(n) run\(n == 1 ? "" : "s")", systemImage: "gearshape.2").font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.goldText)
                            Text(s.project).font(.system(size: 12.5)).foregroundColor(T.muted)
                            Text("last run \(relative(s.updated))").font(.system(size: 12.5)).foregroundColor(T.muted)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundColor(T.muted).padding(.top, 4)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open {
                VStack(spacing: 8) {
                    ForEach(showAll ? job.runs : Array(job.runs.prefix(10))) { r in SessionCard(s: r).id(r.id) }
                    if n > 10 && !showAll {
                        Quick(label: "Show all \(n) runs") { showAll = true }
                    }
                }.padding(.top, 6)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(T.panel))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(hover ? T.lineStrong : T.line, lineWidth: 1))
        .onHover { hover = $0 }
    }
}

struct Segmented: View {
    let options: [(String, String)], value: String, pick: (String) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { o in
                Button { pick(o.0) } label: {
                    Text(o.1).font(.system(size: 12.5, weight: .semibold)).foregroundColor(value == o.0 ? T.text : T.muted)
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(value == o.0 ? T.panel : .clear))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(value == o.0 ? T.line : .clear, lineWidth: 1))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11).fill(T.panel2))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(T.line, lineWidth: 1))
    }
}

/// Project / folder actions: Finder, copy path, Focus, Minimize, Share.
struct ViewActions: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let path: String? = { switch model.sidebar { case .project(let p), .group(let p): return p; default: return nil } }()
        if let path {
            let inFocus = model.inFocus(path)
            HStack(spacing: 6) {
                Quick(label: "Open in Finder", icon: "folder", help: path) { model.openFolder(path) }
                Quick(label: "Copy path", icon: "doc.on.doc", help: "Copy \(path)") { model.copy(path) }
                if inFocus { FocusPill(on: true, help: "In focus. Click to minimize this project’s windows") { model.windowsAction("unfocus", path) } }
                else {
                    Quick(label: "Focus", icon: "viewfinder",
                          help: "Bring every open session in this project to the front and minimize the rest. ⌥-click to add it to what’s already in focus") { model.windowsAction("focus", path) }
                }
                Quick(label: "Minimize", icon: "minus", help: "Minimize this project’s Terminal windows") { model.windowsAction("minimize", path) }
                Quick(label: "Share", icon: "arrowshape.turn.up.right", help: "Make a shareable card for this project") { model.sheet = .share(path) }
                Spacer()
            }
            .padding(.bottom, 6)
        }
    }
}

struct RestoreBanner: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let total = model.restorable
        if let b = model.bulk {
            // Restoring right now: progress, no buttons.
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("Restoring \(min(b.finished + 1, b.total)) of \(b.total)…").font(.system(size: 14, weight: .semibold))
                Text("Each session reopens in its own window. You can keep using Clutch Lab meanwhile.").font(.system(size: 13)).foregroundColor(.white.opacity(0.7))
                Spacer()
            }
            .foregroundColor(.white)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 16).fill(T.sign))
            .padding(.vertical, 6)
        } else if let sc = model.scope {
            // Inside a project: talk about this project's windows. Others get a quiet line, not a big banner.
            let n = model.restorableCount(in: sc.path, inside: sc.inside)
            let name = sc.inside ? Names.folder(sc.path) : (model.all.first { $0.cwd == sc.path }?.project ?? Names.project(sc.path))
            let others = total - n
            if n > 0 {
                big(title: n == 1 ? "1 of \(name)’s windows came back after a restart" : "\(n) of \(name)’s windows came back after a restart",
                    sub: "Claude isn’t running in \(n == 1 ? "it" : "them") yet.",
                    n: n, scope: sc.path, more: others > 0 ? "\(others) more in other projects" : nil)
            } else if others > 0 {
                HStack(spacing: 8) {
                    Text("↩").font(.system(size: 12, weight: .bold)).foregroundColor(T.muted)
                    Text("\(others) window\(others == 1 ? "" : "s") from other projects came back after a restart").font(.system(size: 12.5)).foregroundColor(T.muted)
                    Quick(label: "Restore all", icon: "arrow.counterclockwise") { model.restoreAllNow() }
                    Quick(label: "Review") { model.openRestore(scope: nil) }
                    Spacer()
                }
                .padding(.vertical, 2)
            }
        } else if total > 0 {
            big(title: "\(total) Terminal window\(total == 1 ? "" : "s") came back after your restart",
                sub: "Claude isn’t running in \(total == 1 ? "it" : "them") yet. Restore all brings every session back in its own window.",
                n: total, scope: nil, more: nil)
        }
    }

    func big(title: String, sub: String, n: Int, scope: String?, more: String?) -> some View {
        HStack(spacing: 14) {
            Text("↩").font(.system(size: 17, weight: .bold)).foregroundColor(Color(hex: "#111")).frame(width: 34, height: 34).background(Circle().fill(Color.gold))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14.5, weight: .bold))
                Text(sub).font(.system(size: 13)).foregroundColor(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                if let more {
                    Button { model.openRestore(scope: nil) } label: {
                        Text("\(more) · Review all →").font(.system(size: 12.5, weight: .semibold)).foregroundColor(.gold)
                    }.buttonStyle(.plain).padding(.top, 3)
                }
            }
            Spacer(minLength: 8)
            Button { model.openRestore(scope: scope) } label: {
                Text("Review").font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.35), lineWidth: 1))
            }.buttonStyle(.plain).help("Pick which windows to restore")
            Button { model.restoreAllNow(scope: scope) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 12, weight: .bold))
                    Text(n == 1 ? "Restore" : "Restore all \(n)").font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(Color(hex: "#111"))
                .padding(.horizontal, 12).padding(.vertical, 7).background(RoundedRectangle(cornerRadius: 9).fill(.white))
            }.buttonStyle(.plain).help("Bring every session back in its own window. Windows Clutch Lab isn’t sure about wait for you")
        }
        .foregroundColor(.white)
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 16).fill(T.sign))
        .padding(.vertical, 6)
    }
}

struct Marquee: View {
    var body: some View {
        HStack(spacing: 12) {
            Text("★ FAVORITES").font(.system(size: 13, weight: .heavy)).kerning(2.5).foregroundColor(.gold)
            GeometryReader { g in
                HStack(spacing: 7) { ForEach(0..<max(0, Int(g.size.width / 12)), id: \.self) { _ in Circle().fill(Color.gold.opacity(0.85)).frame(width: 5, height: 5) } }
                    .frame(maxHeight: .infinity)
            }.frame(height: 10)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 12).fill(T.sign))
        .padding(.top, 10).padding(.bottom, 4)
    }
}

struct SearchHead: View {
    @EnvironmentObject var model: AppModel
    let count: Int
    var body: some View {
        let si = model.searchInfo
        let fixes = (si["corrections"] as? [String: String]) ?? [:]
        VStack(alignment: .leading, spacing: 6) {
            if let t = si["time"] as? String {
                if (si["timeRelaxed"] as? Bool) == true { Text("Nothing from **\(t.lowercased())**, so here are matches from any time.").font(.system(size: 12.5)).foregroundColor(T.muted) }
                else { Text("📅 \(t)").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 9).padding(.vertical, 3).background(Capsule().fill(T.panel2)) }
            }
            if !fixes.isEmpty {
                Text("Showing results for **\(fixes.values.joined(separator: ", "))** (you typed \(fixes.keys.joined(separator: ", ")))").font(.system(size: 12.5)).foregroundColor(T.muted)
            }
            HStack {
                Plate(label: "\(count) result\(count == 1 ? "" : "s") for “\(model.query)”")
                Quick(label: "← Back to all sessions") { model.query = "" }
            }
        }
    }
}

/// First launch: a real progress bar instead of a spinner that looks stuck.
struct LoadingSessions: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 12) {
            AppMark(size: 40)
            if let p = model.loadProgress {
                Text("Getting your sessions ready…").font(.system(size: 15, weight: .semibold))
                ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(T.text).frame(width: 260)
                Text("\(p.done) of \(p.total)").font(.mono(12)).foregroundColor(T.muted)
                Text("This only takes a while the first time.").font(.system(size: 12)).foregroundColor(T.muted)
            } else {
                Text("Finding your sessions…").font(.system(size: 15, weight: .semibold))
                ProgressView().progressViewStyle(.linear).tint(T.text).frame(width: 260)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct EmptyState: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let (plate, msg): (String, String) = !model.query.isEmpty ? ("No results", "Nothing matches “\(model.query)”. Try fewer words, or a time like “last week”.")
            : model.sidebar == .favorites ? ("No favorites yet", "No favorites yet. Tap the ★ on any session to add it.")
            : model.sidebar == .live ? ("Nothing here", "Nothing live right now. All quiet.")
            : model.sidebar == .attention ? ("All clear", "Nothing needs you right now. Enjoy the quiet.")
            : ("Nothing here", "No sessions here yet.")
        VStack(spacing: 14) {
            Text(plate).font(.system(size: 18, weight: .heavy)).foregroundColor(.white)
                .padding(.horizontal, 20).padding(.vertical, 12).background(RoundedRectangle(cornerRadius: 6).fill(T.sign))
            Text(msg).foregroundColor(T.muted)
        }
        .frame(maxWidth: .infinity).padding(.top, 90)
    }
}

// MARK: - Session card

struct SessionCard: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    @State private var hover = false
    var body: some View {
        let sel = model.selection == s.id
        let tint = model.projectColor(s.cwd)
        let custom = model.sortMode == "custom" && model.query.isEmpty
        let border: Color = sel ? T.text : (tint.map { $0.opacity(hover ? 0.65 : 0.4) } ?? (hover ? T.lineStrong : T.line))
        HStack(alignment: .top, spacing: 14) {
            if custom { Image(systemName: "line.3.horizontal").font(.system(size: 12, weight: .bold)).foregroundColor(T.lineStrong).padding(.top, 6).help("Drag to reorder") }
            ProjectIcon(cwd: s.cwd, name: s.project, size: 26).padding(.top, 1)
            CardBody(s: s, terms: terms)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                Text(relative(s.updated)).font(.mono(12)).foregroundColor(T.muted)
                QuickAction(s: s, hover: hover)
                // Quiet until you hover; a gold star or focus mark stays as a status.
                HStack(spacing: 10) {
                    if model.sessionInFocus(s.id) || ((hover || sel) && (s.canFocus || s.hasHome)) { FocusToggle(s: s) }
                    if s.favorite || hover || sel {
                        Button { model.toggleFavorite(s.id) } label: {
                            Image(systemName: "star.fill").font(.system(size: 15)).foregroundColor(s.favorite ? .gold : T.lineStrong)
                        }.buttonStyle(.plain).help(s.favorite ? "Remove from favorites (F)" : "Add to favorites (F)")
                    }
                    if (s.needsYou && s.attention?.tty != nil) || s.canFocus { GoArrow(s: s) }
                }
                .frame(height: 22)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(T.panel))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(tint.map { $0.opacity(0.10) } ?? .clear).allowsHitTesting(false))
        .overlay(alignment: .leading) { if let tint { RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 4).padding(.vertical, 12) } }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(border, lineWidth: sel ? 2 : 1))
        .shadow(color: .black.opacity(hover || sel ? 0.10 : 0.04), radius: hover || sel ? 10 : 1, y: hover || sel ? 6 : 1)
        .offset(y: hover ? -1 : 0)
        .animation(.easeOut(duration: 0.18), value: hover)
        .contentShape(Rectangle())
        .onTapGesture { model.selection = model.selection == s.id ? nil : s.id }   // click again to close the details
        .onHover { hover = $0 }
        .contextMenu { CardMenu(s: s) }
        .modifier(Reorderable(enabled: custom, id: s.id))
    }
    var terms: [String] {
        if model.query.isEmpty { return [] }
        let si = model.searchInfo
        return ((si["terms"] as? [String]) ?? model.query.split(separator: " ").map(String.init)) + Array(((si["corrections"] as? [String: String]) ?? [:]).values)
    }
}

/// A search result's title: click to open the session inside its project (leaving the search).
struct SearchTitle: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem, terms: [String]
    @State private var hover = false
    var body: some View {
        Button { model.query = ""; model.sidebar = .project(s.cwd); DispatchQueue.main.async { model.selection = s.id } } label: {
            Text(highlighted(s.title, terms)).font(.system(size: 15.5, weight: .semibold)).kerning(-0.2).lineLimit(1).underline(hover)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help("Open it in \(s.project)")
    }
}

struct CardBody: View {
    let s: SessionItem, terms: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if terms.isEmpty {
                Text(s.title).font(.system(size: 15.5, weight: .semibold)).kerning(-0.2).lineLimit(1)
            } else {
                SearchTitle(s: s, terms: terms)
            }
            CardMeta(s: s).padding(.top, 7)
            if !s.note.isEmpty { Text(s.note).font(.system(size: 13)).foregroundColor(T.muted).lineLimit(2).padding(.top, 8) }
            else if let about = s.summaryAbout { Text(about).font(.system(size: 13)).foregroundColor(T.muted).lineLimit(2).padding(.top, 8).help("Written by Claude") }
            if !s.hits.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(s.hits.prefix(3), id: \.self) { h in
                        (Text(h.role == "user" ? "You: " : h.role == "assistant" ? "Claude: " : "Summary: ").bold().foregroundColor(T.text) + Text(highlighted(h.text, terms)))
                            .font(.system(size: 12.5)).foregroundColor(T.muted).lineLimit(2)
                    }
                }
                .padding(.leading, 10)
                .overlay(Rectangle().fill(T.line).frame(width: 2), alignment: .leading)
                .padding(.top, 10)
            }
        }
    }
}

struct Reorderable: ViewModifier {
    @EnvironmentObject var model: AppModel
    let enabled: Bool, id: String
    func body(content: Content) -> some View {
        if enabled {
            content
                .onDrag { NSItemProvider(object: id as NSString) }
                .onDrop(of: [UTType.plainText], isTargeted: nil) { providers in
                    _ = providers.first?.loadObject(ofClass: NSString.self) { obj, _ in
                        if let dragged = obj as? String { DispatchQueue.main.async { model.move(dragged, before: id); model.show("Order saved") } }
                    }
                    return true
                }
        } else { content }
    }
}

/// The project name on a card: a link to that project's page.
struct ProjectLink: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    @State private var hover = false
    var body: some View {
        Button { model.query = ""; model.sidebar = .project(s.cwd); model.selection = nil } label: {
            Text(s.project).font(.system(size: 12.5)).foregroundColor(hover ? T.text : T.muted).underline(hover).lineLimit(1)
        }
        .buttonStyle(.plain).frame(height: 22).onHover { hover = $0 }.help("Open \(s.project)")
    }
}

struct CardMeta: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    var body: some View {
        Flow(spacing: 12, lineSpacing: 4) {
            StatusLabel(s: s)
            ProjectLink(s: s)
            if s.source == "desktop" {
                Label("Claude Desktop", systemImage: "display").font(.system(size: 12, weight: .medium)).foregroundColor(T.desk).frame(height: 22).fixedSize()
            }
            if let h = s.handle {
                Button { model.copy(h, "Copied \(h). Type it in another Claude session to message this one") } label: {
                    Text(h).font(.mono(11.5, .medium)).foregroundColor(T.ai).frame(height: 22)
                }
                .buttonStyle(.plain).fixedSize().help("This session’s @ name. Type it in another Claude session to send it a message. Click to copy")
            }
            // How much happened here: your messages in the session (where you did the heavy lifting).
            if s.userTurns > 0 {
                Label("\(s.userTurns) message\(s.userTurns == 1 ? "" : "s")", systemImage: "text.bubble").font(.system(size: 12, weight: .medium)).foregroundColor(T.muted)
                    .frame(height: 22).fixedSize().help("You sent \(s.userTurns) message\(s.userTurns == 1 ? "" : "s") in this session")
            }
            if let t = s.tab, let n = s.tabs {
                Label("Tab \(t) of \(n)", systemImage: "rectangle.split.2x1").font(.system(size: 12, weight: .medium)).foregroundColor(T.muted).frame(height: 22).fixedSize()
                    .help(s.tabMates.isEmpty ? "Shares its Terminal window with \(n - 1) other tab\(n == 2 ? "" : "s")" : "Same window as " + s.tabMates.map { "“\($0)”" }.joined(separator: ", "))
            }
        }
    }
}

/// Go to window, as a round arrow: green when it's live, red when it needs you.
struct GoArrow: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    @State private var hover = false
    var body: some View {
        let c: Color = s.needsYou ? T.attn : T.live
        Button { model.focusWindow(s.id) } label: {
            Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                .frame(width: 26, height: 26).background(Circle().fill(c.opacity(hover ? 1 : 0.88)))
                .scaleEffect(hover ? 1.06 : 1)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(s.attention?.text ?? "Go to its Terminal window")
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// Focus toggle, everywhere it appears. Resting, it shows the state (a gold "In focus" pill, or a faint icon);
/// hovering shows exactly what a click will do ("Focus", or "Minimize"), like Following → Unfollow.
struct FocusPill: View {
    let on: Bool
    var compact = false
    var iconOnly = false          // tight spots (sidebar): resting "on" is a small gold icon, words only on hover
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let label: String? = on ? (hover ? "Minimize" : (iconOnly ? nil : "In focus")) : (hover ? "Focus" : nil)
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: on && hover ? "minus" : "viewfinder").font(.system(size: compact ? 10 : 11.5, weight: .bold))
                if let label { Text(label).font(.system(size: compact ? 11 : 12, weight: .semibold)) }
            }
            .foregroundColor(on && !hover ? (iconOnly ? T.goldText : Color(hex: "#111")!) : (hover ? T.text : T.lineStrong))
            .padding(.horizontal, label == nil ? 2 : (compact ? 6 : 8)).padding(.vertical, 3)
            .background(Capsule().fill(on && !hover && !iconOnly ? Color.gold : (hover ? T.panel2 : .clear)))
            .overlay(Capsule().stroke(hover ? T.lineStrong : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize().onHover { hover = $0 }.help(help)
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// Focus for one session: its window in front, every other Terminal window minimized. Focusing another adds it.
struct FocusToggle: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    var body: some View {
        let on = model.sessionInFocus(s.id)
        FocusPill(on: on, help: on ? "In focus. Click to minimize its window" : "Bring this session to the front and minimize every other window. ⌥-click to add it to what’s already in focus") {
            model.toggleSessionFocus(s.id)
        }
    }
}

/// The one-click action on a card, matching the session's state.
struct QuickAction: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem, hover: Bool
    var body: some View {
        if (s.needsYou && s.attention?.tty != nil) || s.canFocus || s.running || !s.cwdExists { EmptyView() }   // go-to-window is the arrow after the star
        else if s.hasHome {
            // Its old window came back after a restart, but Claude isn't running in it: look first, or pick it back up.
            // One button. Peeking at the old window first is in the right-click menu (Show Window).
            Quick(label: model.resuming == s.id ? "Restoring…" : "Restore", icon: "arrow.counterclockwise", help: "Pick the session back up in its old window. Right-click to just look at the window first") { model.selection = s.id; model.resume(s.id) }
        }
        else if hover || model.selection == s.id || model.resuming == s.id {
            Quick(label: model.resuming == s.id ? "Opening…" : "Open & continue", icon: "play.fill", help: "Open Terminal in the right folder and pick the session back up") { model.selection = s.id; model.resume(s.id) }
        }
    }
}

struct CardMenu: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    var body: some View {
        if s.canFocus { Button("Go to Window") { model.focusWindow(s.id) } }
        else if s.hasHome && !s.running && s.cwdExists {
            Button("Show Window") { model.showHome(s.id) }
            Button("Restore in Its Window") { model.resume(s.id) }
        }
        else if !s.running && s.cwdExists { Button("Open & Continue in Terminal") { model.resume(s.id) } }
        if s.canFocus || s.hasHome || model.sessionInFocus(s.id) {
            Button(model.sessionInFocus(s.id) ? "Take Out of Focus" : model.focus.isEmpty ? "Focus on This Session" : "Add to Focus") { model.toggleSessionFocus(s.id) }
        }
        Button(s.favorite ? "Remove from Favorites" : "Add to Favorites") { model.toggleFavorite(s.id) }
        Button("Rename…") { model.selection = s.id; model.editingTitle = true }
        Divider()
        Button("Show Folder in Finder") { model.openFolder(s.cwd) }
        Button("Copy Folder Path") { model.copy(s.cwd) }
        Button("Copy Resume Command") { model.copy(model.resumeCommand(for: s.id), "Command copied") }
        Divider()
        Button("Edit Project…") { model.sheet = .editProject(s.cwd) }
    }
}

// MARK: - Toast

struct ToastView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let t = model.toast {
            HStack(spacing: 10) {
                if let c = t.cwd { ProjectIcon(cwd: c, name: Names.project(c), size: 22) }
                else { AppMark(size: 22) }
                Text(t.text).font(.system(size: 13.5, weight: .medium)).foregroundColor(.white).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                ForEach(t.actions) { a in
                    Button { model.toast = nil; a.run() } label: {
                        Text(a.label).font(.system(size: 12.5, weight: .semibold)).foregroundColor(Color(hex: "#111"))
                            .padding(.horizontal, 10).padding(.vertical, 5).background(RoundedRectangle(cornerRadius: 8).fill(Color.gold))
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .frame(maxWidth: 620)
            .background(Capsule().fill(Color(hex: "#111")!).shadow(color: .black.opacity(0.3), radius: 18, y: 8))
            .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(t.id)
        }
    }
}
