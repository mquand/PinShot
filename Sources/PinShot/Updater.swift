import CryptoKit
import Foundation

@MainActor
final class AppUpdater: ObservableObject {
    @Published var statusMessage: String?
    @Published var isChecking = false

    private let repo = "mquand/PinShot"

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    func checkForUpdates() async {
        guard !isChecking else { return }
        isChecking = true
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
            let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            if latest.compare(currentVersion, options: .numeric) == .orderedDescending {
                statusMessage = String(format: L("updater.available"), latest)
            } else {
                statusMessage = L("updater.up_to_date")
            }
        } catch {
            statusMessage = L("updater.error")
        }
    }
}
