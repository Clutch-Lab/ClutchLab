import SwiftUI
import AppKit
import CoreServices

// MARK: - Permissions: what macOS will ask, checked without surprising anyone

enum Permissions {
    enum State { case notAsked, allowed, denied, notNeeded }

    /// Protected places (macOS asks before an app looks inside) that hold the person's projects.
    static func protectedPlaces(_ cwds: [String]) -> [(name: String, sample: String)] {
        let h = Paths.home.path
        let places: [(String, String)] = [("\(h)/Documents/", "Documents"), ("\(h)/Desktop/", "Desktop"), ("\(h)/Downloads/", "Downloads"),
                                          ("\(h)/Library/Mobile Documents/", "iCloud Drive"), ("/Volumes/", "an external drive")]
        var out: [(String, String)] = []
        for (prefix, name) in places {
            if let c = cwds.first(where: { $0.hasPrefix(prefix) }), !out.contains(where: { $0.0 == name }) { out.append((name, c)) }
        }
        return out
    }

    /// Looking inside each place once. This is what makes macOS show its pop-up (one per place).
    static func askFolders(_ places: [(name: String, sample: String)]) -> State {
        var ok = true
        for p in places { if (try? FileManager.default.contentsOfDirectory(atPath: p.sample)) == nil { ok = false } }
        return ok ? .allowed : .denied
    }

    /// Terminal control, checked silently (ask: false) or asked for (ask: true). Call off the main thread.
    static func terminal(ask: Bool) -> State? {
        var addr = AEAddressDesc()
        let bid = "com.apple.Terminal"
        let made = bid.withCString { AECreateDesc(DescType(typeApplicationBundleID), $0, bid.utf8.count, &addr) }
        guard made == noErr else { return nil }
        defer { AEDisposeDesc(&addr) }
        switch AEDeterminePermissionToAutomateTarget(&addr, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return nil   // Terminal isn't open, so macOS can't say yet
        }
    }

    static func openSettings(_ pane: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }
}

// MARK: - First-run welcome: what Clutch Lab is, the two permissions, and Catch me up

struct WelcomeSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var step = 0
    @State private var folders: Permissions.State = .notAsked
    @State private var terminal: Permissions.State = .notAsked
    @State private var asking = false
    @State private var catchUp = true

    var places: [(name: String, sample: String)] { Permissions.protectedPlaces(Array(Set(model.all.map(\.cwd)))) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<3) { i in Capsule().fill(i <= step ? T.text : T.line).frame(width: i == step ? 22 : 8, height: 6) }
                Spacer()
            }
            .padding(.horizontal, 28).padding(.top, 22)
            Group {
                switch step {
                case 0: welcome
                case 1: permissions
                default: catchMeUp
                }
            }
            .padding(.horizontal, 28).padding(.top, 18)
            Spacer(minLength: 12)
            Rectangle().fill(T.line).frame(height: 1)
            HStack(spacing: 10) {
                if step > 0 { PrimaryButton(label: "Back", primary: false) { withAnimation { step -= 1 } } }
                Spacer()
                if step == 1 && (folders == .notAsked || terminal == .notAsked) {
                    Button("Skip for now") { withAnimation { step = 2 } }.buttonStyle(.link).font(.system(size: 13)).foregroundColor(T.muted)
                }
                PrimaryButton(label: step == 0 ? "Get started" : step == 1 ? "Continue" : "Start using Clutch Lab") {
                    if step < 2 { withAnimation { step += 1 } } else { model.finishWelcome(catchMeUp: catchUp); dismiss() }
                }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
        }
        .frame(width: 580, height: 650)
        .interactiveDismissDisabled()
        .onAppear(perform: check)
    }

    // Step 1
    var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                AppMark(size: 54)
                (Text("CLUTCH").font(.system(size: 30, weight: .black)) + Text(" lab").font(.system(size: 34, design: .serif).italic()))
            }
            Text("Every Claude session, found in seconds.").font(.system(size: 26, weight: .heavy)).kerning(-0.6)
            Text("All your Claude Code sessions in one place. Search for anything you remember, see which ones are still running, and jump right back in, even after your Mac restarts.")
                .font(.system(size: 14.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.fill").font(.system(size: 16)).foregroundColor(T.live).padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your conversations stay on this Mac.").font(.system(size: 14, weight: .bold))
                    Text("Clutch Lab simply shows you the sessions Claude Code already saves on your Mac. Nothing is uploaded, and there’s no account to make.")
                        .font(.system(size: 13)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(T.live.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(T.live.opacity(0.22), lineWidth: 1))
        }
    }

    // Step 2
    var permissions: some View {
        let names = places.map(\.name)
        let where_ = names.count <= 1 ? (names.first ?? "") : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return VStack(alignment: .leading, spacing: 14) {
            Text("Two quick permissions").font(.system(size: 24, weight: .heavy)).kerning(-0.5)
            Text("Your Mac will ask about these. Here’s what each one is for.")
                .font(.system(size: 13.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
            PermissionCard(icon: "folder", title: "Your project folders",
                           lead: names.isEmpty ? "Your projects are in regular folders, so there’s nothing to allow." : "Your projects are in \(where_).",
                           points: names.isEmpty ? [] : ["Checks each project folder is still there",
                                                         "Spots projects it can preview in your browser",
                                                         "Never changes, moves or uploads your files"],
                           skip: "Skip it and everything still works, minus local previews and the days you shipped to GitHub.",
                           macSays: names.isEmpty ? nil : "“Clutch Lab” would like to access files in your \(names.first == "an external drive" ? "removable volumes" : names.first ?? "") folder.", press: "Allow",
                           state: names.isEmpty ? .notNeeded : folders, busy: asking,
                           allow: { askFolders() }, settings: { Permissions.openSettings("Privacy_FilesAndFolders") })
            PermissionCard(icon: "terminal", title: "Controlling Terminal",
                           lead: "This lets you:", numbered: true,
                           points: ["**Continue:** open your session in the right folder",
                                    "**Go to window:** bring the right Terminal window to the front",
                                    "**Nothing else:** it only types what you ask for, like the command that reopens your session"],
                           skip: "Skip it and you can still find and read everything. Continue copies the command for you to paste.",
                           macSays: "“Clutch Lab” wants access to control “Terminal”.", press: "Allow",
                           state: terminal, busy: asking,
                           allow: { askTerminal() }, settings: { Permissions.openSettings("Privacy_Automation") })
        }
    }

    // Step 3
    var catchMeUp: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").foregroundColor(T.ai)
                Text("Catch me up").font(.system(size: 24, weight: .heavy)).kerning(-0.5)
            }
            Text("Want a three-line note on each session: what it is, where you left off, and what’s next? Handy right before a meeting.")
                .font(.system(size: 13.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
            choice(on: catchUp, title: "Yes, write them", text: "Written by your own Claude Code on this Mac, with the account you already use. It uses a little of your Claude usage.") { catchUp = true }
            choice(on: !catchUp, title: "No thanks", text: "You’ll still see every session and its full conversation.") { catchUp = false }
            Text("You can change this anytime in Settings.").font(.system(size: 12)).foregroundColor(T.muted)
        }
    }

    func choice(on: Bool, title: String, text: String, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 16)).foregroundColor(on ? T.text : T.lineStrong).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .bold))
                    Text(text).font(.system(size: 12.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14).fill(on ? T.panel : T.panel2))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(on ? T.text : T.line, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    func check() {
        catchUp = (model.settings["catchMeUp"] as? Bool) ?? true
        if UserDefaults.standard.bool(forKey: "foldersAsked") { folders = UserDefaults.standard.bool(forKey: "foldersAllowed") ? .allowed : .denied }
        DispatchQueue.global().async {
            let t = Permissions.terminal(ask: false)
            DispatchQueue.main.async { if let t { terminal = t } }
        }
    }
    func askFolders() {
        let p = places
        asking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Permissions.askFolders(p)
            DispatchQueue.main.async {
                folders = r; asking = false
                UserDefaults.standard.set(true, forKey: "foldersAsked"); UserDefaults.standard.set(r == .allowed, forKey: "foldersAllowed")
            }
        }
    }
    func askTerminal() {
        asking = true
        DispatchQueue.global(qos: .userInitiated).async {
            // macOS can only ask while Terminal is open: open it quietly in the background first.
            if Permissions.terminal(ask: false) == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = false
                NSWorkspace.shared.openApplication(at: url, configuration: cfg)
                for _ in 0..<20 where Permissions.terminal(ask: false) == nil { Thread.sleep(forTimeInterval: 0.25) }
            }
            let r = Permissions.terminal(ask: true)
            DispatchQueue.main.async { terminal = r ?? .notAsked; asking = false; NSApp.activate(ignoringOtherApps: true) }
        }
    }
}

struct PermissionCard: View {
    let icon: String, title: String, lead: String
    var numbered = false
    var points: [String] = []
    let skip: String
    var macSays: String? = nil, press: String = "OK"
    let state: Permissions.State, busy: Bool
    let allow: () -> Void, settings: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 10).fill(T.panel2))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.system(size: 14.5, weight: .bold))
                    Spacer()
                    switch state {
                    case .allowed: Label("Allowed", systemImage: "checkmark.circle.fill").font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.live)
                    case .notNeeded: Label("Nothing to do", systemImage: "checkmark.circle.fill").font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.live)
                    case .denied: Button("Open Settings") { settings() }.buttonStyle(.link).font(.system(size: 12.5, weight: .semibold))
                    case .notAsked: PrimaryButton(label: busy ? "Asking…" : "Allow", disabled: busy, action: allow)
                    }
                }
                Text(lead).font(.system(size: 13)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                if !points.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(points.indices, id: \.self) { i in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(numbered ? "\(i + 1)." : "•").font(.system(size: 13, weight: .semibold)).foregroundColor(T.muted).frame(width: 14, alignment: .leading)
                                Text((try? AttributedString(markdown: points[i])) ?? AttributedString(points[i])).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                if state == .notAsked, let m = macSays { MacPreview(text: m, press: press).padding(.top, 2) }
                if state == .denied { Text("Not allowed. " + skip + " You can turn it on in System Settings → Privacy & Security.").font(.system(size: 12)).foregroundColor(T.attn).fixedSize(horizontal: false, vertical: true) }
                else if state == .notAsked { Text(skip).font(.system(size: 12)).foregroundColor(T.muted.opacity(0.85)).italic().fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(T.panel))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(T.line, lineWidth: 1))
    }
}


/// A tiny picture of the macOS dialog that's about to appear, and which button to press.
struct MacPreview: View {
    let text: String, press: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "macwindow").font(.system(size: 13)).foregroundColor(T.muted)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your Mac will show:").font(.system(size: 11, weight: .semibold)).foregroundColor(T.muted)
                Text(text).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Text("Click \(press)").font(.system(size: 11.5, weight: .bold)).foregroundColor(.white)
                .padding(.horizontal, 8).padding(.vertical, 4).background(RoundedRectangle(cornerRadius: 6).fill(Color.cobalt)).fixedSize()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(T.panel2))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(T.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

/// Shown the first time you press Continue or Go to window, if Terminal control was skipped earlier.
struct TerminalPrimer: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "terminal").font(.system(size: 18, weight: .semibold)).frame(width: 38, height: 38).background(RoundedRectangle(cornerRadius: 10).fill(T.panel2))
                Text("One quick thing first").font(.system(size: 20, weight: .heavy))
            }
            Text("To open your session in the right window, Clutch Lab needs to control Terminal. It only types what you ask for, like the command that reopens your session.")
                .font(.system(size: 13.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
            MacPreview(text: "“Clutch Lab” wants access to control “Terminal”.", press: "Allow")
            Text("You only need to do this once.").font(.system(size: 12)).foregroundColor(T.muted)
            HStack {
                Spacer()
                PrimaryButton(label: "Not now", primary: false) { model.primerDone(allow: false) }.keyboardShortcut(.cancelAction)
                PrimaryButton(label: "Continue") { model.primerDone(allow: true) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 480)
    }
}
