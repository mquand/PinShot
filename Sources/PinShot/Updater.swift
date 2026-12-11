import AppKit
import Combine
import Foundation

enum UpdateError: LocalizedError {
    case translocated
    case notInApplications
    case appNotFound
    case wrongApp
    case toolFailed(String)

    var errorDescription: String? {
        switch self {
        case .translocated, .notInApplications:
            return L("updater.install_needs_applications")
        case .appNotFound, .wrongApp:
            return L("updater.install_bad_package")
        case .toolFailed(let tool):
            return "\(L("updater.install_failed")) (\(tool))"
        }
    }
}

@MainActor
final class AppUpdater: ObservableObject {
    @Published var statusMessage: String?
    @Published var isChecking = false
    @Published var isDownloading = false
    @Published var isInstalling = false
    @Published var latestReleaseURL: URL?
    @Published var latestVersion: String?
    @Published var downloadURL: URL?

    private let repo = "mquand/PinShot"

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    var releasesPageURL: URL {
        URL(string: "https://github.com/\(repo)/releases/latest")!
    }

    var hasUpdate: Bool {
        downloadURL != nil
    }

    var isBusy: Bool {
        isChecking || isDownloading || isInstalling
    }

    func checkForUpdates() async {
        guard !isChecking, !isDownloading, !isInstalling else { return }
        isChecking = true
        latestReleaseURL = nil
        latestVersion = nil
        downloadURL = nil
        defer { isChecking = false }
        statusMessage = L("updater.checking")

        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            statusMessage = L("updater.error")
            return
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                statusMessage = L("updater.up_to_date")
                return
            }
            if let htmlURL = json["html_url"] as? String {
                latestReleaseURL = URL(string: htmlURL)
            }

            let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            guard latest.compare(currentVersion, options: .numeric) == .orderedDescending else {
                statusMessage = L("updater.up_to_date")
                return
            }

            latestVersion = latest
            downloadURL = Self.pickAsset(from: json)
            if downloadURL != nil {
                statusMessage = String(format: L("updater.available"), latest)
            } else if let page = latestReleaseURL {
                statusMessage = String(format: L("updater.available_page"), latest)
                NSWorkspace.shared.open(page)
            } else {
                statusMessage = String(format: L("updater.available"), latest)
            }
        } catch {
            statusMessage = L("updater.error")
        }
    }

    /// Downloads the release, replaces the installed app and reopens it. The
    /// running process keeps its old files until it exits, so renaming the
    /// bundle first is safe and lets the new copy take its place immediately.
    func downloadUpdate() async {
        guard let downloadURL, !isDownloading, !isInstalling else { return }
        isDownloading = true
        statusMessage = L("updater.downloading")

        let destination: URL
        do {
            let (tempURL, response) = try await URLSession.shared.download(from: downloadURL)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw URLError(.badServerResponse)
            }

            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
            var target = downloads.appendingPathComponent(downloadURL.lastPathComponent)
            if FileManager.default.fileExists(atPath: target.path) {
                let base = target.deletingPathExtension().lastPathComponent
                let ext = target.pathExtension
                target = downloads.appendingPathComponent(
                    "\(base)-\(Int(Date().timeIntervalSince1970)).\(ext)"
                )
            }
            try FileManager.default.moveItem(at: tempURL, to: target)
            destination = target
        } catch {
            isDownloading = false
            statusMessage = L("updater.download_error")
            return
        }
        isDownloading = false

        guard destination.pathExtension.lowercased() == "dmg" else {
            statusMessage = L("updater.downloaded")
            NSWorkspace.shared.open(destination)
            return
        }

        isInstalling = true
        statusMessage = L("updater.installing")

        let appURL = Bundle.main.bundleURL
        do {
            try await Task.detached(priority: .userInitiated) {
                try Self.install(dmg: destination, appURL: appURL)
            }.value
        } catch {
            isInstalling = false
            // Keep the manual path working: open the DMG and Applications so the
            // user can drag the new build over the old one.
            statusMessage = L("updater.install_failed")
            NSWorkspace.shared.open(destination)
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
            return
        }

        isInstalling = false
        statusMessage = L("updater.relaunching")
        Self.scheduleRelaunch(of: appURL)
    }

    // MARK: - Install

    nonisolated private static func install(dmg: URL, appURL: URL) throws {
        let fm = FileManager.default

        guard !appURL.path.contains("/AppTranslocation/") else {
            throw UpdateError.translocated
        }
        guard appURL.path.contains("/Applications/") else {
            throw UpdateError.notInApplications
        }

        let mount = fm.temporaryDirectory
            .appendingPathComponent("PinShotUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mount) }

        try run("/usr/bin/hdiutil", [
            "attach", dmg.path,
            "-nobrowse", "-noautoopen", "-readonly",
            "-mountpoint", mount.path
        ])
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"]) }

        let contents = try fm.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
        guard let appInDmg = contents.first(where: { $0.pathExtension == "app" }) else {
            throw UpdateError.appNotFound
        }
        guard Bundle(url: appInDmg)?.bundleIdentifier == "com.pinshot.app" else {
            throw UpdateError.wrongApp
        }

        let staging = fm.temporaryDirectory
            .appendingPathComponent("PinShotStage-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: staging) }

        // --noqtn strips the quarantine flag so the new build does not trip
        // Gatekeeper after the update.
        try run("/usr/bin/ditto", ["--noqtn", appInDmg.path, staging.path])

        // Move the old bundle aside first: the running process is unaffected and
        // the new copy can land on the expected path in one step.
        let backup = appURL.deletingLastPathComponent()
            .appendingPathComponent(".PinShot-old-\(Int(Date().timeIntervalSince1970)).app")
        try fm.moveItem(at: appURL, to: backup)
        do {
            try fm.moveItem(at: staging, to: appURL)
        } catch {
            try? fm.moveItem(at: backup, to: appURL)
            throw error
        }
        try? fm.trashItem(at: backup, resultingItemURL: nil)
        if fm.fileExists(atPath: backup.path) {
            try? fm.removeItem(at: backup)
        }
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError.toolFailed((tool as NSString).lastPathComponent)
        }
    }

    /// The helper waits for the current process to disappear before launching the
    /// replacement, otherwise LaunchServices would just activate the old app.
    @MainActor
    private static func scheduleRelaunch(of appURL: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", "sleep 0.6; /usr/bin/open \"$1\"", "_", appURL.path
        ]
        try? process.run()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            NSApp.terminate(nil)
        }
    }

    private static func pickAsset(from json: [String: Any]) -> URL? {
        guard let assets = json["assets"] as? [[String: Any]] else { return nil }
        let preferred = assets.first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
            ?? assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
        guard let urlString = preferred?["browser_download_url"] as? String else { return nil }
        return URL(string: urlString)
    }
}
