import SwiftUI
import AppKit

/// The small Clutch Lab mark for the menu bar: a template image, so macOS tints it for light and dark menu bars.
enum MenuBarIcon {
    static let image: NSImage = {
        let size = NSSize(width: 20, height: 16)
        let img = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 0.5), xRadius: 4, yRadius: 4)
            path.lineWidth = 1.4
            NSColor.black.setStroke(); path.stroke()
            let c = NSAttributedString(string: "C", attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .black), .foregroundColor: NSColor.black])
            let l = NSAttributedString(string: "l", attributes: [.font: NSFontManager.shared.convert(NSFont(name: "Georgia", size: 12) ?? .systemFont(ofSize: 12), toHaveTrait: .italicFontMask), .foregroundColor: NSColor.black])
            c.draw(at: NSPoint(x: 4, y: 1.6))
            l.draw(at: NSPoint(x: 11.4, y: 1))
            return true
        }
        img.isTemplate = true
        return img
    }()
}

struct MenuBarLabel: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let attn = model.all.filter { $0.needsYou }.count
        HStack(spacing: 3) {
            Image(nsImage: MenuBarIcon.image)
            if attn > 0 { Text("\(attn)").font(.system(size: 12, weight: .semibold)) }
        }
    }
}

/// The panel that drops down from the menu bar: search, what needs you, what's live, and recent sessions.
struct MenuBarPanel: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var q = ""
    @State private var listHeight: CGFloat = 200
    @FocusState private var searching: Bool

    var body: some View {
        let needs = model.all.filter { $0.needsYou }
        let recent = model.all.filter { !$0.needsYou && !$0.automated }.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
        let found = matches
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Find a session…", text: $q).textFieldStyle(.plain).font(.system(size: 14)).focused($searching)
                    .onSubmit { if let s = found.first { open(s) } }
                if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }.buttonStyle(.plain) }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.06)))
            .padding(10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !q.isEmpty {
                        if found.isEmpty { Text("Nothing matches “\(q)”").font(.system(size: 12.5)).foregroundColor(.secondary).padding(12) }
                        ForEach(found.prefix(8)) { row($0) }
                    } else {
                        if !needs.isEmpty { section("Needs you"); ForEach(needs) { row($0) } }
                        section(recent.isEmpty ? "No sessions yet" : "Recent")
                        if recent.isEmpty { Text("Start Claude Code in Terminal and your sessions show up here.").font(.system(size: 12.5)).foregroundColor(.secondary).padding(.horizontal, 14).padding(.bottom, 8) }
                        ForEach(recent.prefix(5)) { row($0) }
                    }
                }
                .padding(.vertical, 6)
                .background(GeometryReader { g in Color.clear.preference(key: MenuListHeight.self, value: g.size.height) })
            }
            .frame(height: min(max(listHeight, 44), 420))
            .onPreferenceChange(MenuListHeight.self) { listHeight = $0 }
            Divider()
            HStack {
                Button("Open Clutch Lab") { showMain() }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).font(.system(size: 13)).foregroundColor(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 340)
        .onAppear { model.menuOpen = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { searching = true } }
        .onDisappear { model.menuOpen = false }
    }

    var matches: [SessionItem] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return model.all.filter { s in
            let hay = (s.title + " " + s.project + " " + (s.handle ?? "") + " " + (s.summaryAbout ?? "")).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
        .sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
    }

    func section(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 10.5, weight: .bold)).kerning(1).foregroundColor(.secondary)
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)
    }

    func row(_ s: SessionItem) -> some View {
        MenuRow(s: s) { open(s) }
    }

    /// Live: go to its window. Otherwise: continue it in Terminal (and show it in the app).
    func open(_ s: SessionItem) {
        if s.canFocus || (s.needsYou && s.attention?.tty != nil) { model.focusWindow(s.id) }
        else { showMain(); model.selection = s.id; model.resume(s.id) }
        q = ""
    }

    func showMain() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) { w.makeKeyAndOrderFront(nil) }
        else { openWindow(id: "main") }
    }
}

private struct MenuListHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct MenuRow: View {
    @EnvironmentObject var model: AppModel
    let s: SessionItem
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ProjectIcon(cwd: s.cwd, name: s.project, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(s.project + " · " + relative(s.updated)).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                status
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(hover ? Color.primary.opacity(0.08) : .clear))
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(s.canFocus ? "Go to its window" : s.running ? "Open in Claude Desktop" : s.hasHome ? "Restore in its old window" : "Open & continue in Terminal")
    }
    @ViewBuilder var status: some View {
        if s.needsYou { label(T.attn, "Needs you") }
        else if s.working { HStack(spacing: 4) { WorkingDots(color: .gold); Text(s.workVerb).font(.system(size: 11, weight: .semibold)).foregroundColor(T.goldText) }.fixedSize() }
        else if s.running { label(T.live, "Live") }
        else if hover { Text(s.canFocus ? "Go to window" : s.hasHome ? "Restore" : "Open & continue").font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary) }
    }
    func label(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Circle().fill(c).frame(width: 6, height: 6); Text(t).font(.system(size: 11, weight: .semibold)).foregroundColor(c) }.fixedSize()
    }
}
