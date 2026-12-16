// Shared GitHub Releases update checker powering both the launch toast notification and Settings updater.

import Foundation
import Observation
import os

private let updateServiceLog = Logger(subsystem: "com.music.bitchord", category: "AppUpdateService")

/// GitHub Release payload decoded from the repository's latest release endpoint.
struct GitHubRelease: Decodable, Equatable {
    let tagName: String
    let name: String
    let body: String
    let htmlURL: String
    let assets: [GitHubAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case name, body, assets
    }
}

/// Downloadable release asset metadata including SHA-256 digest and upload state.
struct GitHubAsset: Decodable, Equatable {
    let name: String
    let browserDownloadURL: String
    let size: Int64
    let state: String?
    let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size, state, digest
    }

    var expectedSHA256: String? {
        guard let digest else { return nil }
        let clean = digest.hasPrefix("sha256:") ? String(digest.dropFirst(7)) : digest
        return clean.count == 64 ? clean.lowercased() : nil
    }
}

/// Errors raised while querying or verifying GitHub Releases updates.
enum AppUpdateError: LocalizedError {
    case invalidURL
    case badResponse(Int)
    case fileWrite
    case sizeMismatch(actual: Int64, expected: Int64)
    case checksumMismatch

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid GitHub API URL."
        case .badResponse(let code):
            return "GitHub returned HTTP \(code). Check your internet connection."
        case .fileWrite:
            return "Could not write the downloaded file to disk."
        case .sizeMismatch:
            return "Downloaded IPA size does not match the release."
        case .checksumMismatch:
            return "Downloaded IPA failed its SHA-256 verification."
        }
    }
}

/// Polls GitHub Releases for newer builds once per launch and drives the in-app update toast and Settings screen.
@MainActor
@Observable
final class AppUpdateService {
    static let shared = AppUpdateService()

    struct AvailableUpdate: Equatable {
        let version: String
        let release: GitHubRelease
        let asset: GitHubAsset?
    }

    enum CheckResult: Equatable {
        case upToDate(version: String)
        case updateAvailable(AvailableUpdate)
    }

    let apiURL = "https://api.github.com/repos/K007-K/BitChord/releases/latest"
    let releasesPageURL = "https://github.com/K007-K/BitChord/releases/latest"

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    private(set) var availableUpdate: AvailableUpdate?
    var activeToastVersion: String?
    @ObservationIgnored private var checkedThisLaunch = false

    private init() {}

    /// Checks once per cold launch and raises an auto-dismissing toast when a newer GitHub release is live.
    func checkOnLaunch() async {
        // Sona is a fork: the release feed below is the original app's, so its updates are not Sona's.
        // No automatic check, no toast. Settings → Updater still checks when asked.
        guard UserDefaults.standard.bool(forKey: "autoCheckForUpdates") else { return }
        guard !checkedThisLaunch else { return }
        checkedThisLaunch = true
        do {
            if case .updateAvailable(let update) = try await checkForUpdates() {
                activeToastVersion = update.version
            }
        } catch {
            updateServiceLog.error("Launch update check failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Queries GitHub Releases and compares the latest tag against the installed version.
    func checkForUpdates() async throws -> CheckResult {
        do {
            let release = try await fetchLatestRelease()
            let latestVersion = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if isNewer(latestVersion, than: currentVersion) {
                let asset = selectIPAAsset(from: release)
                let update = AvailableUpdate(version: latestVersion, release: release, asset: asset)
                availableUpdate = update
                return .updateAvailable(update)
            }
            availableUpdate = nil
            return .upToDate(version: latestVersion)
        } catch {
            updateServiceLog.error("checkForUpdates failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    func dismissToast() {
        activeToastVersion = nil
    }

    func fetchLatestRelease() async throws -> GitHubRelease {
        do {
            guard let url = URL(string: apiURL) else {
                throw AppUpdateError.invalidURL
            }
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 30
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("BitChord-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw AppUpdateError.badResponse((response as? HTTPURLResponse)?.statusCode ?? 0)
            }
            return try JSONDecoder().decode(GitHubRelease.self, from: data)
        } catch {
            updateServiceLog.error("fetchLatestRelease error: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    func selectIPAAsset(from release: GitHubRelease) -> GitHubAsset? {
        release.assets.first(where: {
            $0.name.lowercased().hasSuffix(".ipa") && ($0.state == nil || $0.state == "uploaded")
        }) ?? release.assets.first(where: { $0.name.lowercased().hasSuffix(".ipa") })
    }

    /// Numeric dotted comparison matching Android's AppUpdateChecker: pre-release builds (-betaN)
    /// rank below a plain release of the same numbers.
    func isNewer(_ latestRaw: String, than currentRaw: String) -> Bool {
        let latest = parseVersion(latestRaw)
        let current = parseVersion(currentRaw)
        let count = max(latest.parts.count, current.parts.count)
        for i in 0..<count {
            let a = i < latest.parts.count ? latest.parts[i] : 0
            let b = i < current.parts.count ? current.parts[i] : 0
            if a != b { return a > b }
        }
        return current.isPreRelease && !latest.isPreRelease
    }

    private func parseVersion(_ raw: String) -> (parts: [Int], isPreRelease: Bool) {
        let dash = raw.firstIndex(of: "-")
        let base = dash.map { String(raw[..<$0]) } ?? raw
        let parts = base.split(separator: ".").map { Int($0) ?? 0 }
        return (parts, dash != nil)
    }
}
