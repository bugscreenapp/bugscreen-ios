@testable import BugScreenSDK
import XCTest

@MainActor
final class RuntimeConfigLoadTests: XCTestCase {
    private let settings = ResolvedSdkConfig(showBranding: true, reportTypes: ["Question"])

    func testTransientErrorsOnly() {
        let transient = [408, 429, 500, 502, 503, 504]
        for status in transient + [400, 401, 403, 404, 501] {
            let error = BugScreenSDKError.httpError(status: status, code: nil, message: nil)
            XCTAssertEqual(RuntimeConfigLoad.isTransient(error), transient.contains(status))
        }
        for code: URLError.Code in [
            .notConnectedToInternet,
            .timedOut,
            .networkConnectionLost,
            .cannotConnectToHost,
            .cannotFindHost,
            .dnsLookupFailed,
        ] {
            XCTAssertTrue(RuntimeConfigLoad.isTransient(URLError(code)))
        }
        for code: URLError.Code in [.cancelled, .serverCertificateUntrusted, .secureConnectionFailed, .badURL] {
            XCTAssertFalse(RuntimeConfigLoad.isTransient(URLError(code)))
        }
        XCTAssertFalse(RuntimeConfigLoad.isTransient(BugScreenSDKError.invalidResponse))
        XCTAssertFalse(RuntimeConfigLoad.isTransient(CancellationError()))
    }

    func testExhaustionThenManualRetryRestartsBudgetAndCachesSuccess() async {
        var calls = 0
        var delays: [Int] = []
        var published = 0
        let load = RuntimeConfigLoad(fetch: { [settings] in
            calls += 1
            if calls < 8 { throw URLError(.timedOut) }
            return settings
        }, waitForRetry: { delays.append($0) }, publish: { _ in published += 1 })
        let exhausted = await load.awaitRecovery()
        XCTAssertNil(exhausted)
        XCTAssertEqual(delays, [1, 2, 4, 8, 16])
        XCTAssertEqual(calls, 6)
        _ = await load.load(retry: false)
        XCTAssertEqual(calls, 6)
        _ = await load.load(retry: true)
        let recovered = await load.awaitRecovery()
        XCTAssertEqual(recovered?.reportTypes, settings.reportTypes)
        XCTAssertEqual(delays, [1, 2, 4, 8, 16, 1])
        _ = await load.load(retry: true)
        XCTAssertEqual(published, 1)
        XCTAssertEqual(calls, 8)
    }

    func testJoiningFailedAttemptPreservesRemainingBackoff() async {
        let response = Gate()
        var calls = 0
        var delays: [Int] = []
        let load = RuntimeConfigLoad(fetch: {
            calls += 1
            if calls == 2 { await response.wait() }
            throw URLError(.timedOut)
        }, waitForRetry: { delays.append($0) }, publish: { _ in XCTFail("Unexpected success") })
        await fulfillment(of: [response.started], timeout: 2)
        Task { response.resume() }
        let joined = await load.load(retry: true)
        XCTAssertNil(joined)
        _ = await load.awaitRecovery()
        XCTAssertEqual(delays, [1, 2, 4, 8, 16])
        XCTAssertEqual(calls, 6)
    }

    func testManualRetryReplacesTimerOrJoinsRunningRequest() async {
        for duringRequest in [false, true] {
            let timer = Gate()
            let response = Gate()
            var calls = 0
            let load = RuntimeConfigLoad(fetch: { [settings] in
                calls += 1
                if calls == 1 { throw URLError(.notConnectedToInternet) }
                await response.wait()
                return settings
            }, waitForRetry: { _ in await timer.wait() }, publish: { _ in })
            await fulfillment(of: [timer.started], timeout: 2)
            if duringRequest {
                timer.resume()
                await fulfillment(of: [response.started], timeout: 2)
            }
            let reopened = await load.load(retry: false)
            XCTAssertNil(reopened)
            let first = Task { await load.load(retry: true) }
            if !duringRequest {
                await fulfillment(of: [response.started], timeout: 2)
                timer.resume()
            }
            let second = Task { await load.load(retry: true) }
            response.resume()
            let results = await [first.value, second.value]
            XCTAssertEqual(results.compactMap { $0?.reportTypes }, [settings.reportTypes, settings.reportTypes])
            XCTAssertEqual(calls, 2)
        }
    }

    func testCancellationDuringWaitOrRequestIgnoresLateCompletion() async {
        for duringRequest in [false, true] {
            let gate = Gate()
            let done = expectation(description: "Cancelled work returned")
            var calls = 0
            let load = RuntimeConfigLoad(fetch: { [settings] in
                calls += 1
                if !duringRequest { throw URLError(.timedOut) }
                await gate.wait()
                done.fulfill()
                return settings
            }, waitForRetry: { _ in
                await gate.wait()
                done.fulfill()
            }, publish: { _ in XCTFail("Stale settings") })
            await fulfillment(of: [gate.started], timeout: 2)
            load.cancel()
            gate.resume()
            await fulfillment(of: [done], timeout: 2)
            let stale = await load.load(retry: true)
            XCTAssertNil(stale)
            XCTAssertEqual(calls, 1)
        }
    }

    @MainActor
    private final class Gate {
        let started = XCTestExpectation(description: "Reached controlled suspension")
        private var continuation: CheckedContinuation<Void, Never>?

        func wait() async {
            await withCheckedContinuation {
                continuation = $0
                started.fulfill()
            }
        }

        func resume() {
            continuation?.resume()
            continuation = nil
        }
    }
}
