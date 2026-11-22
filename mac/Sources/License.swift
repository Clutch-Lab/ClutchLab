import SwiftUI
import AppKit
import Sparkle

// MARK: - Licence (Polar license keys)
//
// The only times Clutch Lab goes online:
//  • activating or deactivating a key (sends the key and this Mac's name to Polar, our payment partner)
//  • a quiet re-check about once a week, so refunded keys stop working
//  • the daily update check (Sparkle reads clutchlab.io/appcast.xml; sends nothing about you)
// Nothing about your sessions is ever sent. If the internet is down, the app keeps working.

enum Polar {
    /// Your Polar organization ID (Polar → Settings → General). Release builds refuse to build with the placeholder.
    static let organizationID = "c372af18-6785-41d8-9dd9-a6d191247a8e"
    static let api = URL(string: "https://api.polar.sh/v1/customer-portal/license-keys/")!
    /// Where buyers find their key and downloads.
    static let portal = URL(string: "https://polar.sh/clutchlab/portal")!
    static let buy = URL(string: "https://clutchlab.io/#pricing")!
}

@MainActor
final class License: ObservableObject {
    static let shared = License()

    @Published private(set) var key: String?
    @Published private(set) var activationID: String?
    @Published var busy = false
    @Published var error: String?

    var isActive: Bool {
        #if CLUTCH_DEV
        return true
        #else
        return activationID != nil
        #endif
    }
    var maskedKey: String {
        guard let k = key, k.count > 8 else { return key ?? "" }
        return String(repeating: "•", count: 8) + k.suffix(6)
    }
    static var macName: String { Host.current().localizedName ?? "Mac" }

    private let d = UserDefaults.standard
    private init() {
        key = d.string(forKey: "license.key")
        activationID = d.string(forKey: "license.activation")
    }

    // MARK: actions

    func activate(_ raw: String) async {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { error = "Paste your license key first."; return }
        busy = true; error = nil; defer { busy = false }
        do {
            let (code, json) = try await post("activate", ["key": k, "organization_id": Polar.organizationID, "label": License.macName])
            switch code {
            case 200...299:
                guard let id = json["id"] as? String else { error = "Polar sent an unexpected reply. Please try again."; return }
                save(key: k, activation: id)
            case 403: error = "This key is already on 3 Macs. Open Clutch Lab on one you no longer use and choose Settings → Deactivate this Mac, then try again."
            case 404: error = "That key wasn’t found. Check you copied the whole key from your receipt email."
            case 422: error = "That doesn’t look like a Clutch Lab key. Check your receipt email."
            default: error = "Couldn’t activate right now (\(code)). Please try again in a minute."
            }
        } catch {
            self.error = "Couldn’t reach the license server. Check your internet connection and try again."
        }
    }

    func deactivate() async {
        guard let k = key, let id = activationID else { clear(); return }
        busy = true; error = nil; defer { busy = false }
        do {
            let (code, _) = try await post("deactivate", ["key": k, "organization_id": Polar.organizationID, "activation_id": id])
            // 404: already removed on Polar's side. Either way this Mac's seat is free.
            if (200...299).contains(code) || code == 404 { clear() }
            else { error = "Couldn’t deactivate right now (\(code)). Please try again." }
        } catch {
            self.error = "Couldn’t reach the license server, so this Mac is still counted. Try again when you’re online."
        }
    }

    /// Quiet weekly check. Only a clear "no" from Polar (refunded, disabled, or deactivated) turns the app off;
    /// being offline never does.
    func revalidateIfDue() async {
        #if CLUTCH_DEV
        return
        #else
        guard let k = key, let id = activationID else { return }
        let last = d.double(forKey: "license.checked")
        guard Date().timeIntervalSince1970 - last > 7 * 86_400 else { return }
        guard let (code, json) = try? await post("validate", ["key": k, "organization_id": Polar.organizationID, "activation_id": id]) else { return }
        if (200...299).contains(code) {
            if let status = json["status"] as? String, status != "granted" { clear(reason: "This license key is no longer active. If you think that’s a mistake, email hello@clutchlab.io.") }
            else { d.set(Date().timeIntervalSince1970, forKey: "license.checked") }
        } else if code == 404 {
            clear(reason: "This Mac was deactivated. Enter your key to use Clutch Lab here again.")
        }
        #endif
    }

    // MARK: plumbing

    private func save(key k: String, activation id: String) {
        d.set(k, forKey: "license.key"); d.set(id, forKey: "license.activation")
        d.set(Date().timeIntervalSince1970, forKey: "license.checked")
        key = k; activationID = id
    }
    private func clear(reason: String? = nil) {
        d.removeObject(forKey: "license.activation"); d.removeObject(forKey: "license.checked")
        activationID = nil; error = reason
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

// MARK: - Activation screen (shown instead of the app until a key is entered)

struct ActivateView: View {
    @ObservedObject var license = License.shared
    @State private var text = ""
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            HStack(spacing: 0) {
                Text("CLUTCH").font(.system(size: compact ? 17 : 22, weight: .black)).kerning(0.4)
                Text("lab").font(.custom("Georgia-Italic", size: compact ? 19 : 25)).padding(.leading, 2)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Enter your license key").font(.system(size: compact ? 16 : 22, weight: .heavy)).kerning(-0.3)
                Text("It’s in your receipt email from Polar. One key works on up to 3 of your Macs.")
                    .font(.system(size: 13)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
            }
            TextField("XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX", text: $text)
                .textFieldStyle(.plain).font(.system(size: 14, design: .monospaced))
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(T.panel2))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(T.lineStrong, lineWidth: 1))
                .onSubmit { go() }
            if let e = license.error {
                Text(e).font(.system(size: 12.5)).foregroundColor(T.attn).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                PrimaryButton(label: license.busy ? "Activating…" : "Activate", disabled: license.busy) { go() }
                    .keyboardShortcut(.defaultAction)
                Spacer()
                Button("Find my key") { NSWorkspace.shared.open(Polar.portal) }.buttonStyle(.link).font(.system(size: 12.5))
                Button("Buy Clutch Lab") { NSWorkspace.shared.open(Polar.buy) }.buttonStyle(.link).font(.system(size: 12.5))
            }
            Text("🔒 Activating sends only your key and this Mac’s name (\(License.macName)). Your sessions never leave this Mac.")
                .font(.system(size: 11.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(compact ? 18 : 32)
        .frame(width: compact ? 340 : 480)
        .background(RoundedRectangle(cornerRadius: 18).fill(T.panel))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(T.line, lineWidth: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(T.bg)
        .foregroundColor(T.text)
        .onAppear { if text.isEmpty, let k = license.key { text = k } }
    }
    private func go() { Task { await license.activate(text) } }
}

/// Settings section: which key, this Mac, deactivate, version and updates.
struct LicenseSection: View {
    @ObservedObject var license = License.shared
    @State private var confirm = false
    var body: some View {
        SetSection(title: "License & updates") {
            RowCard {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clutch Lab \(AppUpdater.current)").font(.system(size: 13, weight: .semibold))
                    Text(license.key == nil ? "Developer build" : "Key \(license.maskedKey) · active on \(License.macName)")
                        .font(.system(size: 12)).foregroundColor(T.muted)
                    Text("Updates install with one click. Clutch Lab checks once a day.").font(.system(size: 12)).foregroundColor(T.muted)
                }
                Spacer()
                Quick(label: "Check for updates") { AppUpdater.check() }
            }
            if license.key != nil {
                HStack(spacing: 10) {
                    Quick(label: license.busy ? "Deactivating…" : "Deactivate this Mac", style: .attn) { confirm = true }
                    Text("Frees this Mac’s spot so you can use your key on another one.").font(.system(size: 12)).foregroundColor(T.muted)
                }
                if let e = license.error { Text(e).font(.system(size: 12)).foregroundColor(T.attn).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .alert("Deactivate Clutch Lab on this Mac?", isPresented: $confirm) {
            Button("Deactivate", role: .destructive) { Task { await license.deactivate() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clutch Lab will ask for your key again here. Your names, pins and settings stay on this Mac.")
        }
    }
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
