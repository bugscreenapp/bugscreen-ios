import Foundation

@MainActor
final class RuntimeConfigLoad {
    private static let delays = [1, 2, 4, 8, 16]
    private let fetch: () async throws -> ResolvedSdkConfig
    private let waitForRetry: (Int) async throws -> Void
    private let publish: (ResolvedSdkConfig) -> Void
    private var request: Task<ResolvedSdkConfig?, Never>?
    private var timer: Task<Void, Never>?
    private var cached: ResolvedSdkConfig?
    private var retryIndex = 0
    private var cancelled = false

    init(
        fetch: @escaping () async throws -> ResolvedSdkConfig,
        waitForRetry: @escaping (Int) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0) * 1_000_000_000) },
        publish: @escaping (ResolvedSdkConfig) -> Void
    ) {
        self.fetch = fetch
        self.waitForRetry = waitForRetry
        self.publish = publish
        start()
    }

    static func isTransient(_ error: Error) -> Bool {
        if case let BugScreenSDKError.httpError(status, _, _) = error {
            return [408, 429, 500, 502, 503, 504].contains(status)
        }
        guard let urlError = error as? URLError else { return false }
        return [.notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost,
                .networkConnectionLost, .timedOut].contains(urlError.code)
    }

    private func start() {
        request = Task {
            defer { request = nil }
            do {
                try Task.checkCancellation()
                let settings = try await fetch()
                try Task.checkCancellation()
                cached = settings
                publish(settings)
                return settings
            } catch {
                guard !Task.isCancelled else { return nil }
                SDKLog.internalLog("Config fetch failed", type: .error)
                if Self.isTransient(error), retryIndex < Self.delays.count {
                    scheduleRetry()
                }
                return nil
            }
        }
    }

    private func scheduleRetry() {
        let seconds = Self.delays[retryIndex]
        retryIndex += 1
        timer = Task {
            do {
                try await waitForRetry(seconds)
                try Task.checkCancellation()
                timer = nil
                start()
            } catch {
                // Manual retry or shutdown superseded this wait.
            }
        }
    }

    func load(retry: Bool) async -> ResolvedSdkConfig? {
        guard !cancelled, cached == nil else { return cached }
        if retry, request == nil {
            timer?.cancel()
            timer = nil
            retryIndex = 0
            start()
        }
        // Keep the error visible while automatic requests run.
        if !retry, retryIndex > 0 { return nil }
        return await request?.value
    }

    func awaitRecovery() async -> ResolvedSdkConfig? {
        while !Task.isCancelled {
            if let timer {
                await timer.value
            } else if let request {
                _ = await request.value
            } else {
                return cached
            }
        }
        return nil
    }

    func cancel() {
        cancelled = true
        timer?.cancel()
        timer = nil
        request?.cancel()
        request = nil
        cached = nil
    }
}
