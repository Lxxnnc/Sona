// Reports opt-in foreground activity to the configured BitChord server.
import Foundation

@MainActor
public final class AppUsageReporter {
    private nonisolated static let endpoint: URL? = {
        guard let host = Bundle.main.object(forInfoDictionaryKey: "BITCHORD_ANALYTICS_HOST") as? String,
              host.contains("."), host.allSatisfy({ $0.isLetter || $0.isNumber || ".-".contains($0) })
        else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/api/ios-activity"
        return components.url
    }()

    public nonisolated static var isConfigured: Bool { endpoint != nil }

    private struct Report: Encodable {
        let id: String
        let version: String
        let device: String
        let open: Bool
        var first: Bool
        #if targetEnvironment(simulator)
        let simulator = true
        #else
        let simulator = false
        #endif
    }

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()
    private var reporting = false
    private var task: Task<Void, Never>?

    public init() {}

    public func update(settings: AppSettings, foreground: Bool, isPad: Bool) {
        guard let endpoint = Self.endpoint, let id = settings.analyticsID() else {
            task?.cancel()
            task = nil
            reporting = false
            return
        }
        guard foreground != reporting else { return }
        reporting = foreground
        task?.cancel()
        var report = Report(id: id,
                            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
                            device: isPad ? "iPad" : "iPhone", open: foreground,
                            first: foreground && !settings.hasReportedUsage)
        task = Task { [session] in
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                repeat {
                    guard !Task.isCancelled, settings.appAnalyticsChoice == .allowed else { return }
                    request.httpBody = try JSONEncoder().encode(report)
                    do {
                        let (_, response) = try await session.data(for: request)
                        if (response as? HTTPURLResponse)?.statusCode == 204 {
                            if report.first {
                                settings.markUsageReported(for: id)
                                report.first = false
                            }
                        } else {
                            DebugLog.w("AppUsage", "Activity report declined")
                        }
                    } catch {
                        if Task.isCancelled { return }
                        DebugLog.d("AppUsage", "Activity report unavailable")
                    }
                    guard foreground else { return }
                    try await Task.sleep(for: .seconds(Int.random(in: 280...320)))
                } while !Task.isCancelled
            } catch is CancellationError {
                return
            } catch {
                DebugLog.w("AppUsage", "Unable to prepare activity report")
            }
        }
    }
}
