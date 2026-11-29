import SwiftUI
import AppKit
import Sparkle

// MARK: - Supporter keys (Clutch Lab is free; a key from Polar adds a badge and, later, early features)
//
// The only times Clutch Lab goes online:
//  • checking a supporter key, if you add one (sends only the key to Polar, our payment partner), then a quiet re-check about once a week
//  • with a key: reading clutchlab.io/founding.json about once a day to show your Founding badge (sends nothing about you)
//  • the daily update check (Sparkle reads clutchlab.io/appcast.xml; sends nothing about you)
// Nothing about your sessions is ever sent. With no key, Clutch Lab only checks for updates.

import CryptoKit

enum Polar {
    /// Your Polar organization ID (Polar → Settings → General). Release builds refuse to build with the placeholder.
    static let organizationID = "c372af18-6785-41d8-9dd9-a6d191247a8e"
    static let api = URL(string: "https://api.polar.sh/v1/customer-portal/license-keys/")!
    /// Where supporters find their key.
    static let portal = URL(string: "https://polar.sh/clutchlab/portal")!
    static let support = URL(string: "https://clutchlab.io/#pricing")!
    static let founding = URL(string: "https://clutchlab.io/founding.json")!
    /// Products whose keys we know today (for reference; any granted key from our Polar organization counts,
    /// so new products like Supporter and Founding work without an app update).
    static let knownBenefits: [String: String] = [
        "e0e3203a-a1bd-4257-a62d-7a8a0d924843": "Mac",
        "b55da816-372c-40d0-bdc2-5fe22cf68195": "Team of 5",
        "e8fd5d97-d7e2-4fda-84e1-43a1b2acd18e": "Team of 10",
    ]
}

/// Features open to anyone with a valid supporter key. Nothing is gated yet.
enum EarlyAccess {
    @MainActor static var enabled: Bool { License.shared.isSupporter }
}

@MainActor
final class License: ObservableObject {
    static let shared = License()

    enum Badge: Equatable {
        case founding(Int), foundingTeam(Int), supporter
        var label: String {
            switch self {
            case .founding(let n): return "Founding member #\(n)"
            case .foundingTeam(let n): return "Founding team #\(n)"
            case .supporter: return "Supporter"
            }
        }
        var isFounding: Bool { self != .supporter }
    }

    @Published private(set) var key: String?
    @Published private(set) var valid = false
    @Published private(set) var badge: Badge?
    @Published var busy = false
    @Published var error: String?

    /// Clutch Lab works fully without a key; this is only for the badge and early access.
    var isSupporter: Bool { key != nil && valid }
    var maskedKey: String {
        guard let k = key, k.count > 8 else { return key ?? "" }
        return String(repeating: "•", count: 8) + k.suffix(6)
    }

    private let d = UserDefaults.standard
    private init() {
        key = d.string(forKey: "license.key")
        // People who activated a paid key before Clutch Lab went free are supporters too.
        valid = key != nil && (d.bool(forKey: "supporter.valid") || d.string(forKey: "license.activation") != nil)
        badge = valid ? Self.decode(d.string(forKey: "supporter.badge")) ?? .supporter : nil
    }

    // MARK: actions

    func add(_ raw: String) async {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { error = "Paste your supporter key first."; return }
        busy = true; error = nil; defer { busy = false }
        do {
            let (code, json) = try await post("validate", ["key": k, "organization_id": Polar.organizationID])
            switch code {
            case 200...299:
                guard (json["status"] as? String ?? "granted") == "granted" else { error = "This key isn’t active anymore. If you think that’s a mistake, email hello@clutchlab.io."; return }
                d.set(k, forKey: "license.key"); d.set(true, forKey: "supporter.valid"); d.set(Date().timeIntervalSince1970, forKey: "license.checked")
                key = k; valid = true
                if badge == nil { setBadge(.supporter) }
                await refreshBadge(force: true)
            case 404: error = "That key wasn’t found. Check you copied the whole key from your receipt email."
            case 422: error = "That doesn’t look like a Clutch Lab key. Check your receipt email."
            default: error = "Couldn’t check the key right now (\(code)). Please try again in a minute."
            }
        } catch {
            self.error = "Couldn’t reach Polar. Check your internet connection and try again."
        }
    }

    /// Forget the key on this Mac. Clutch Lab keeps working exactly the same.
    func remove() {
        for k in ["license.key", "license.activation", "license.checked", "supporter.valid", "supporter.badge", "supporter.badgeChecked"] { d.removeObject(forKey: k) }
        key = nil; valid = false; badge = nil; error = nil
    }

    /// Quiet checks at launch: the key about once a week, the badge about once a day.
    /// Being offline never changes anything; only a clear "no" from Polar removes the badge.
    func refreshIfDue() async {
        guard let k = key else { return }
        if Date().timeIntervalSince1970 - d.double(forKey: "license.checked") > 7 * 86_400,
           let (code, json) = try? await post("validate", ["key": k, "organization_id": Polar.organizationID]) {
            if (200...299).contains(code) {
                let ok = (json["status"] as? String ?? "granted") == "granted"
                valid = ok; d.set(ok, forKey: "supporter.valid"); d.set(Date().timeIntervalSince1970, forKey: "license.checked")
                if !ok { badge = nil }
            } else if code == 404 {
                valid = false; badge = nil; d.set(false, forKey: "supporter.valid")
            }
        }
        if valid { await refreshBadge(force: false) }
    }

    /// Founding numbers come from clutchlab.io/founding.json: {members: {sha256(key): {n, team}}}.
    /// Only a hash of the key is compared, on this Mac; nothing is sent.
    func refreshBadge(force: Bool) async {
        guard let k = key, valid else { return }
        if !force && Date().timeIntervalSince1970 - d.double(forKey: "supporter.badgeChecked") < 86_400 { return }
        var r = URLRequest(url: Polar.founding, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.httpMethod = "GET"
        guard let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let members = json["members"] as? [String: Any] ?? [:]
        let hash = SHA256.hash(data: Data(k.utf8)).map { String(format: "%02x", $0) }.joined()
        if let m = members[hash] as? [String: Any], let n = (m["n"] as? Int) ?? (m["n"] as? Double).map(Int.init) {
            setBadge((m["team"] as? Bool ?? false) ? .foundingTeam(n) : .founding(n))
        } else {
            setBadge(.supporter)
        }
        d.set(Date().timeIntervalSince1970, forKey: "supporter.badgeChecked")
    }

    #if CLUTCH_DEV
    /// Screenshots only: pretend a key and badge are present (nothing is saved).
    func debugPreview(_ b: Badge?) { key = b == nil ? nil : "DEMO0000-0000-0000-0000-0000C1A7B2"; valid = b != nil; badge = b }
    #endif

    // MARK: plumbing

    private func setBadge(_ b: Badge) {
        badge = b
        let s: String
        switch b { case .founding(let n): s = "founding:\(n)"; case .foundingTeam(let n): s = "team:\(n)"; case .supporter: s = "supporter" }
        d.set(s, forKey: "supporter.badge")
    }
    private static func decode(_ s: String?) -> Badge? {
        guard let s else { return nil }
        let parts = s.split(separator: ":"), n = parts.count > 1 ? Int(parts[1]) : nil
        switch parts.first {
        case "founding": return n.map { .founding($0) }
        case "team": return n.map { .foundingTeam($0) }
        case "supporter": return .supporter
        default: return nil
        }
    }
    private func post(_ path: String, _ body: [String: Any]) async throws -> (Int, [String: Any]) {
        var r = URLRequest(url: Polar.api.appendingPathComponent(path), timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: r)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, json)
    }
}

// MARK: - Badge pill (gold for Founding, quiet with a heart for Supporter)

struct SupporterBadge: View {
    let badge: License.Badge
    var small = false
    var scale: CGFloat = 1     // share cards draw it larger
    var body: some View {
        let gold = Color(hex: "#f3d58a")!, k = scale
        HStack(spacing: (small ? 5 : 6) * k) {
            if badge.isFounding {
                FoundingGem(gold: gold).frame(width: (small ? 13 : 15) * k, height: (small ? 13 : 15) * k)
                switch badge {
                case .founding(let n), .foundingTeam(let n):
                    (Text(badge == .foundingTeam(n) ? "Founding team " : "Founding member ").foregroundColor(gold) + Text("#\(n)").foregroundColor(.white))
                default: EmptyView()
                }
            } else {
                Image(systemName: "heart.fill").font(.system(size: (small ? 10 : 11.5) * k, weight: .bold)).foregroundColor(Color(hex: "#ff4d5e")!)
                Text("Supporter").foregroundColor(.white)
            }
        }
        .font(.system(size: (small ? 11.5 : 12.5) * k, weight: .semibold)).lineLimit(1).fixedSize()
        .padding(.horizontal, (small ? 9 : 11) * k).frame(height: (small ? 24 : 28) * k)
        .background(Capsule().fill(badge.isFounding ? Color(hex: "#0b0b0d")! : Color(hex: "#26262b")!))
        .overlay(Capsule().stroke(badge.isFounding ? gold.opacity(0.35) : Color.white.opacity(0.08), lineWidth: k))
    }
}

/// The website's faceted gem (16×16 viewBox), drawn natively.
struct FoundingGem: View {
    let gold: Color
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 16
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            var gem = Path()
            gem.move(to: pt(4.6, 2.2)); gem.addLine(to: pt(11.4, 2.2)); gem.addLine(to: pt(14.5, 6.2)); gem.addLine(to: pt(8, 14)); gem.addLine(to: pt(1.5, 6.2)); gem.closeSubpath()
            ctx.fill(gem, with: .color(gold))
            var f = Path()
            f.move(to: pt(1.5, 6.2)); f.addLine(to: pt(14.5, 6.2))
            f.move(to: pt(6, 2.2)); f.addLine(to: pt(5, 6.2)); f.addLine(to: pt(8, 14)); f.addLine(to: pt(11, 6.2)); f.addLine(to: pt(10, 2.2))
            ctx.stroke(f, with: .color(Color(hex: "#121212")!.opacity(0.45)), style: StrokeStyle(lineWidth: 0.8 * k, lineJoin: .round))
        }
    }
}

/// Bottom of the sidebar: your badge, or a quiet way to add a key.
struct SupporterFooter: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var license = License.shared
    @State private var hover = false
    var body: some View {
        Button { model.sheet = .settings } label: {
            if let b = license.badge, license.isSupporter {
                SupporterBadge(badge: b, small: true)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "heart").font(.system(size: 11, weight: .semibold))
                    Text("Have a supporter key?").font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(hover ? T.text : T.muted)
            }
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Clutch Lab is free. Supporters get a badge and early features. Opens Settings.")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 16)
    }
}

/// Settings section: version, updates, and the optional supporter key.
struct LicenseSection: View {
    @ObservedObject var license = License.shared
    @State private var text = ""
    @State private var confirm = false
    var body: some View {
        SetSection(title: "Updates & support") {
            RowCard {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clutch Lab \(AppUpdater.current)").font(.system(size: 13, weight: .semibold))
                    Text("Free. Checks for updates once a day.").font(.system(size: 12)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Quick(label: "Check for updates") { AppUpdater.check() }
            }
            if license.isSupporter, let b = license.badge {
                RowCard {
                    VStack(alignment: .leading, spacing: 6) {
                        SupporterBadge(badge: b)
                        Text("Key \(license.maskedKey). Thank you for supporting Clutch Lab 💛").font(.system(size: 12)).foregroundColor(T.muted)
                    }
                    Spacer()
                    Quick(label: "Remove key") { confirm = true }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Supporter key (optional)").font(.system(size: 12.5, weight: .semibold))
                    Text("Supporters get a badge here and early access to new features. It’s in your receipt email from Polar.")
                        .font(.system(size: 12)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        TextField("XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX", text: $text)
                            .textFieldStyle(.roundedBorder).font(.system(size: 12.5, design: .monospaced))
                            .onSubmit { go() }
                        Quick(label: license.busy ? "Checking…" : "Add key") { go() }
                    }
                    if let e = license.error { Text(e).font(.system(size: 12)).foregroundColor(T.attn).fixedSize(horizontal: false, vertical: true) }
                    HStack(spacing: 14) {
                        Button("Find my key") { NSWorkspace.shared.open(Polar.portal) }.buttonStyle(.link).font(.system(size: 12))
                        Button("Become a supporter") { NSWorkspace.shared.open(Polar.support) }.buttonStyle(.link).font(.system(size: 12))
                    }
                    Text("🔒 Checking a key sends only the key to Polar. Your sessions never leave this Mac.")
                        .font(.system(size: 11.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .alert("Remove your supporter key from this Mac?", isPresented: $confirm) {
            Button("Remove", role: .destructive) { license.remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clutch Lab keeps working exactly the same. You can add the key again any time.")
        }
    }
    private func go() { guard !license.busy else { return }; Task { await license.add(text); if license.isSupporter { text = "" } } }
}

// MARK: - Updates (Sparkle: checks clutchlab.io/appcast.xml daily, one click to install and relaunch)

enum AppUpdater {
    static let controller: SPUStandardUpdaterController = {
        #if CLUTCH_DEV
        let start = false   // everyday builds don't offer to replace themselves
        #else
        let start = true
        #endif
        return SPUStandardUpdaterController(startingUpdater: start, updaterDelegate: nil, userDriverDelegate: nil)
    }()
    static func check() { controller.checkForUpdates(nil) }
    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
}
