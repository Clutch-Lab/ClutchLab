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
    if let v = opt("view") { model.sidebar = SidebarItem.from(v) }
    if args.count > 2, !args[2].hasPrefix("--") { model.query = args[2] }
    try? await Task.sleep(nanoseconds: 9_000_000_000)
    if args.contains("--select") { model.selection = model.visible.first?.id }
    let size: NSSize
    let root: AnyView
    switch opt("sheet") {
    case "settings": size = NSSize(width: 560, height: 720); root = AnyView(SettingsSheet())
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
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    exit(0)
}
NSApplication.shared.run()
