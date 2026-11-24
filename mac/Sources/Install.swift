import AppKit

// MARK: - Running from the installer
// Opening the app straight from the disk image works, until a restart or eject unmounts it and the app "vanishes".
// So at launch we offer to move it to Applications in one click, and keep a reminder up until it's moved.

enum Install {
    static var bundle: URL { Bundle.main.bundleURL }

    /// On the installer's disk image, or a hidden read-only copy macOS made because the app was never moved.
    static var fromInstaller: Bool {
        let p = bundle.path
        return p.hasPrefix("/Volumes/") || p.contains("/AppTranslocation/")
    }

    static func checkAtLaunch() {
        guard fromInstaller else { return }
        DispatchQueue.main.async { ask() }
    }

    static func ask() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Finish installing Clutch Lab"
        a.informativeText = "Move it to your Applications folder so it stays after you restart and gets updates.\n\nRight now it’s running from the installer, so it will disappear the next time you restart your Mac."
        a.addButton(withTitle: "Move to Applications (Recommended)")
        a.addButton(withTitle: "Keep Running from Installer")
        if a.runModal() == .alertFirstButtonReturn { move() }
    }

    static func move() {
        let fm = FileManager.default
        var dir = URL(fileURLWithPath: "/Applications")
        if !fm.isWritableFile(atPath: dir.path) {
            // No admin rights: the Applications folder in your home works the same.
            dir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let dest = dir.appendingPathComponent(bundle.lastPathComponent)
        do {
            if fm.fileExists(atPath: dest.path) {
                if version(of: dest) >= version(of: bundle) {
                    // Already installed and just as new: open that one instead of replacing it.
                    relaunch(dest); return
                }
                // An older copy: quit it if it's open, then put it in the Trash (recoverable).
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                where app.bundleURL?.standardizedFileURL == dest.standardizedFileURL { app.terminate() }
                Thread.sleep(forTimeInterval: 1)
                try fm.trashItem(at: dest, resultingItemURL: nil)
            }
            try fm.copyItem(at: bundle, to: dest)
            // The copy is identical to the one macOS already checked. Confirm Apple's signature is intact, then clear
            // the "downloaded" flag so macOS runs it from Applications instead of a hidden temporary copy.
            guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", dest.path]) == 0 else {
                try? fm.trashItem(at: dest, resultingItemURL: nil)
                throw ClutchError("The copy didn’t pass macOS’s signature check.")
            }
            _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", dest.path])
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn’t move it automatically"
            a.informativeText = "In the installer window, drag Clutch Lab onto the Applications folder, then open it from Applications.\n\n(\(error.localizedDescription))"
            a.runModal()
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
            return
        }
        relaunch(dest)
    }

    /// Opens the installed copy once this one has quit, then ejects the installer.
    static func relaunch(_ app: URL) {
        let volume = installerVolume() ?? ""
        let pid = ProcessInfo.processInfo.processIdentifier
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$1\"; if [ -n \"$2\" ]; then /bin/sleep 1; /usr/bin/hdiutil detach \"$2\" -quiet; fi",
                       "sh", app.path, volume]
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        try? p.run()
        NSApp.terminate(nil)
    }

    /// The mounted installer this app came from, so it can be ejected afterwards.
    static func installerVolume() -> String? {
        let p = bundle.path
        if p.hasPrefix("/Volumes/") { return "/Volumes/" + p.dropFirst(9).split(separator: "/").first.map(String.init)! }
        // Translocated: look for a mounted disk that holds this same app.
        let name = bundle.lastPathComponent, id = Bundle.main.bundleIdentifier
        for v in (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? [] {
            let candidate = "/Volumes/\(v)/\(name)"
            if let b = Bundle(path: candidate), b.bundleIdentifier == id { return "/Volumes/\(v)" }
        }
        return nil
    }

    /// The build number (what updates compare too), so a newer test build of the same version still replaces an older one.
    static func version(of app: URL) -> [Int] {
        let info = Bundle(url: app)?.infoDictionary
        let v = (info?["CFBundleVersion"] as? String) ?? (info?["CFBundleShortVersionString"] as? String) ?? "0"
        let parts = v.split(separator: ".").map { Int($0) ?? 0 }
        return parts + Array(repeating: 0, count: max(0, 3 - parts.count))
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit(); return p.terminationStatus
    }
}

private extension Array where Element == Int {
    static func >= (a: [Int], b: [Int]) -> Bool { !a.lexicographicallyPrecedes(b) }
}
