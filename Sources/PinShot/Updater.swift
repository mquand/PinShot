import AppKit
import Combine
import Foundation

@MainActor
final class AppUpdater: ObservableObject {
    @Published var statusMessage: String?
    @Published var isChecking = false
    @Published var isDownloading = false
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

    func checkForUpdates() async {
        guard !isChecking, !isDownloading else { return }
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

    /// Downloads the release DMG into ~/Downloads and opens it so the user can
    /// drag the new build into Applications.
    func downloadUpdate() async {
        guard let downloadURL, !isDownloading else { return }
        isDownloading = true
        defer { isDownloading = false }
        statusMessage = L("updater.downloading")

        do {
            let (tempURL, response) = try await URLSession.shared.download(from: downloadURL)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw URLError(.badServerResponse)
            }

            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
            var destination = downloads.appendingPathComponent(downloadURL.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) {
                let base = destination.deletingPathExtension().lastPathComponent
                let ext = destination.pathExtension
                destination = downloads.appendingPathComponent("\(base)-\(Int(Date().timeIntervalSince1970)).\(ext)")
            }
            try FileManager.default.moveItem(at: tempURL, to: destination)

            statusMessage = String(format: L("updater.downloaded"), destination.lastPathComponent)
            NSWorkspace.shared.open(destination)
        } catch {
            statusMessage = L("updater.download_error")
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
