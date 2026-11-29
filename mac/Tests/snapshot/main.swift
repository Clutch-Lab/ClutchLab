import AppKit
import SwiftUI
// Renders the real app window (or one of its dialogs) to a PNG, for checking the design without
// screen-recording permission.
// Usage: snapshot <out.png> [query] [--select] [--dark] [--view=<sidebar key>] [--sheet=settings|restore|help|edit|share]
let args = CommandLine.arguments
let out = args.count > 1 ? args[1] : "/tmp/clutch.png"
func opt(_ name: String) -> String? { args.first { $0.hasPrefix("--\(name)=") }.map { String($0.dropFirst(name.count + 3)) } }
NSApplication.shared.setActivationPolicy(.prohibited)
Task { @MainActor in
    let model = AppModel()
    UserDefaults.standard.set(opt("sheet") != "welcome", forKey: "welcomed")
    if let tf = opt("tf") { UserDefaults.standard.set(tf, forKey: "activityTf") }
    model.start()
    model.sheet = nil
    if args.contains("--dark") { model.appearance = "dark" }
    if args.contains("--light") { model.appearance = "light" }
    if let v = opt("view") { model.sidebar = SidebarItem.from(v) }
    if args.count > 2, !args[2].hasPrefix("--") { model.query = args[2] }
    try? await Task.sleep(nanoseconds: UInt64((Double(opt("wait") ?? "9") ?? 9) * 1_000_000_000))
    switch opt("fake") {   // pretend states of the "Getting ready" bar
    case "getting": model.firstPassDone = false; model.loadProgress = (340, 1200); model.terminalChecked = false; model.terminalWindows = 37
    case "problem": model.terminalProblem = "Terminal didn't respond. macOS may be showing a pop-up asking to let Clutch Lab control Terminal. Look for it (it can hide behind windows), click OK, then try again."
    case "restore":   // pretend 5 windows came back after a restart: 2 in the first project, 3 elsewhere
        let free = model.all.filter { !$0.running && $0.cwdExists }
        let first = free.first?.cwd ?? ""
        let mine = free.filter { $0.cwd == first }.prefix(2), other = free.filter { $0.cwd != first }.prefix(3)
        let tabs = (Array(mine) + Array(other)).enumerated().map { i, s in
            HomeTab(tty: "/dev/ttys09\(i)", ctitle: "", window: s.title, tab: 1, tabs: 1, restoredAt: "Nov 23 at 9:02 AM", folder: Names.folder(s.cwd), claude: true, sid: s.id, how: i == 3 ? "folder" : "sure") }
        LiveState.shared.homes = Dictionary(uniqueKeysWithValues: tabs.map { ($0.sid!, $0.tty) })
        Live.shared.testTabs(tabs)
        LiveState.shared.windows = [["/dev/ttys090", "/dev/ttys091"]]   // the first two share one window
        if opt("view") == "first" { model.sidebar = .project(first) }
        model.refresh(); try? await Task.sleep(nanoseconds: 2_500_000_000)
        if opt("sheet") == "restore" { model.restoreScope = opt("view") == "first" ? first : nil }
    case "homes":   // pretend two sessions' old windows came back after a restart
        let running = Running.shared.sessions()
        let ids = model.all.filter { !$0.running && !$0.favorite && $0.cwdExists && running[$0.id] == nil }.prefix(2).map(\.id)
        LiveState.shared.homes = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, "/dev/ttys09\($0.offset)") })
        model.refresh(); try? await Task.sleep(nanoseconds: 2_500_000_000)
        if let first = ids.first { model.selection = first }
    default: break
    }
    if args.contains("--focus") {   // pretend the first session with a window is in focus (screen only, nothing saved)
        if let s = model.all.first(where: { $0.canFocus || $0.hasHome }) { model.focus = [AppModel.FocusChip(id: s.id, label: s.title, cwd: s.cwd)] }
    }
    if args.contains("--select") { model.selection = model.visible.first?.id }
    if let qs = opt("searchcmp") {
        // The new full-text search next to the older word scan, on your real sessions.
        for q in qs.split(separator: "|").map(String.init) {
            for ft in [false, true] {
                Search.useFullText = ft
                let t0 = Date()
                let r = Search.run(q).0
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                print("\(ft ? "NEW" : "old") “\(q)” \(r.count) results, \(ms) ms: " + r.prefix(5).map { String(($0["title"] as? String ?? "").prefix(38)) }.joined(separator: " | "))
            }
        }
        exit(0)
    }
    if opt("sheet") == "card" {
        let a = Activity.summary()
        // the exported image itself, exactly as Copy/Save/Share make it
        var o = CardOptions(); o.tf = opt("tf") ?? "7d"; o.theme = opt("theme") ?? "midnight"; o.name = "Builder"; o.kind = opt("kind") ?? "activity"
        if let b = opt("badge") { let n = Int(b.split(separator: ":").last ?? "") ?? 1; o.badge = b.hasPrefix("founding") ? .founding(n) : b == "supporter" ? .supporter : nil }
        if let pr = opt("project") { o.project = "/demo"; o.name = pr; o.by = "Builder" }
        let p = makePeriod(a, tf: o.tf, cwdOf: { id in model.all.first { $0.id == id }?.cwd })
        let r = ImageRenderer(content: ShareCardView(p: p, o: o, streakDays: a.streak, f: FocusStats(a))); r.scale = 1
        try! NSBitmapImageRep(cgImage: r.cgImage!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
        exit(0)
    }
    let size: NSSize
    let root: AnyView
    switch opt("sheet") {
    case "settings": size = NSSize(width: 560, height: 720); root = AnyView(SettingsSheet())
    case "support":
        let b = opt("badge") ?? "none", n = Int(b.split(separator: ":").last ?? "") ?? 1
        License.shared.debugPreview(b.hasPrefix("founding") ? .founding(n) : b.hasPrefix("team") ? .foundingTeam(n) : b == "supporter" ? .supporter : nil)
        size = NSSize(width: 820, height: 340)
        root = AnyView(HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("…").foregroundColor(T.muted).padding(.leading, 12)
                ProjectRowsDemo()
                SupporterFooter()
                Spacer()
            }.padding(.top, 20).padding(.horizontal, 12).frame(width: 260).frame(maxHeight: .infinity).background(T.panel)
            Rectangle().fill(T.line).frame(width: 1)
            VStack(alignment: .leading) { LicenseSection(); Spacer() }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background(T.bg))
    case "restore": size = NSSize(width: 640, height: 720); root = AnyView(RestoreSheet())
    case "help": size = NSSize(width: 520, height: 640); root = AnyView(HelpSheet())
    case "edit": size = NSSize(width: 500, height: 720); root = AnyView(EditProjectSheet(cwd: model.all.first?.cwd ?? ""))
    case "welcome": size = NSSize(width: 580, height: 650); root = AnyView(WelcomeSheet(step: Int(opt("step") ?? "0") ?? 0))
    case "primer": size = NSSize(width: 480, height: 330); root = AnyView(TerminalPrimer())
    case "menubar": size = NSSize(width: 340, height: 600); root = AnyView(MenuBarPanel())
    case "share": size = NSSize(width: 920, height: 680); root = AnyView(ShareSheet(project: nil))
    default: size = NSSize(width: Double(opt("width") ?? "1440") ?? 1440, height: Double(opt("height") ?? "900") ?? 900); root = AnyView(RootView())
    }
    let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    win.contentView = NSHostingView(rootView: root.environmentObject(model).foregroundColor(T.text).background(T.panel).frame(width: size.width, height: size.height))
    win.setFrameOrigin(NSPoint(x: -4000, y: -4000))
    win.orderFrontRegardless()
    try? await Task.sleep(nanoseconds: 2_500_000_000)
    let v = win.contentView!
    let scale = Double(opt("scale") ?? "") ?? 0   // --scale=2 for crisp marketing images
    let rep = scale > 0
        ? NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width * scale), pixelsHigh: Int(v.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        : v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    rep.size = v.bounds.size
    v.cacheDisplay(in: v.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    exit(0)
}
NSApplication.shared.run()

/// A few made-up sidebar rows so the footer sits in context.
struct ProjectRowsDemo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach([("🚀", "Launch page"), ("📈", "Fundraise"), ("✉️", "Growth")], id: \.1) { e, t in
                HStack(spacing: 10) { Text(e).frame(width: 26); Text(t).font(.system(size: 14.5, weight: .medium)); Spacer() }
                    .padding(.horizontal, 12).frame(height: 38)
            }
        }
    }
}
