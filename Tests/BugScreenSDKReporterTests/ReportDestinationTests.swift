@testable import BugScreenSDK
import Combine
import UIKit
import ViewInspector
import XCTest

@MainActor
final class ReportDestinationTests: XCTestCase {
    func testNativeMenuListsDestinationsAndLocksDuringSubmit() throws {
        let destinations = TestDestinations()
        let model = BugReportViewModel(onDismiss: {}, submitter: TestDestinationSubmitter(), destinations: destinations)
        let view = try BugReportView(viewModel: model).inspect()
        let menu = try view.find(ViewType.Menu.self)
        XCTAssertFalse(try menu.isDisabled())
        XCTAssertNoThrow(try menu.find(text: "App — Org B"))
        model.submissionState = .submitting
        XCTAssertTrue(try BugReportView(viewModel: model).inspect().find(ViewType.Menu.self).isDisabled())
    }

    func testOnlyValidDefaultAndOrdinaryHostHaveNoAppField() throws {
        let destinations = TestDestinations()
        destinations.choices = [destinations.choices[0]]
        let model = BugReportViewModel(onDismiss: {}, submitter: TestDestinationSubmitter(), destinations: destinations)
        let view = try BugReportView(viewModel: model).inspect()
        XCTAssertThrowsError(try view.find(text: "App — Org A"))
        XCTAssertThrowsError(try view.find(text: SDKStrings.destinationLabel))
        XCTAssertThrowsError(try view.find(ViewType.Menu.self))
        let sdk = BugReportViewModel(onDismiss: {}, submitter: TestDestinationSubmitter())
        XCTAssertThrowsError(try BugReportView(viewModel: sdk).inspect().find(text: SDKStrings.destinationLabel))
    }

    func testOnlyRemainingAppRequiresDirectSelectionWithoutMenu() async throws {
        let destinations = TestDestinations()
        destinations.choices = [destinations.choices[1]]
        destinations.selected = nil
        let model = makeModel(destinations) { _ in .ready(ReporterConfiguration(showBranding: false, reportTypes: ["Bug"])) }
        model.loadConfigurationIfNeeded()
        await settle()
        let view = try BugReportView(viewModel: model).inspect()
        XCTAssertNil(destinations.selected)
        XCTAssertThrowsError(try view.find(ViewType.Menu.self))
        try view.find(button: "App — Org B").tap()
        await settle()
        XCTAssertEqual(destinations.selected?.id, "b")
        XCTAssertEqual(model.configurationState, .ready)
        XCTAssertThrowsError(try BugReportView(viewModel: model).inspect().find(text: "App — Org B"))
    }

    func testAccountReporterLoadsAndRetriesBeforeItsDestinationIsSelected() async throws {
        let destinations = TestDestinations()
        destinations.choices = []
        destinations.selected = nil
        var initialResult: CheckedContinuation<ReporterConfigurationResult, Never>?
        let model = BugReportViewModel(
            onDismiss: {},
            submitter: TestDestinationSubmitter(),
            destinations: destinations,
            configurationLoader: { retry in
                if retry {
                    return .ready(ReporterConfiguration(showBranding: false, reportTypes: ["Question"]))
                }
                return await withCheckedContinuation { initialResult = $0 }
            },
            waitsForInitialConfiguration: true,
            interceptDraftSubmit: { _ in true }
        )
        model.loadConfigurationIfNeeded()
        await settle()
        let result = try XCTUnwrap(initialResult)
        let loading = try BugReportView(viewModel: model).inspect()
        XCTAssertNoThrow(try loading.find(text: "Loading report settings"))
        XCTAssertThrowsError(try loading.find(text: "Report an issue"))

        result.resume(returning: .unavailable)
        await settle()
        XCTAssertEqual(model.configurationState, .error)
        model.retryConfiguration()
        await settle()
        XCTAssertEqual(model.configurationState, .ready)
        XCTAssertEqual(model.reportTypes, ["Question"])
    }

    func testAccountReporterDismissesWhenTheHostNeedsToOpenCheckout() async {
        let destinations = TestDestinations()
        destinations.selected = nil
        var dismissals = 0
        let model = BugReportViewModel(
            onDismiss: { dismissals += 1 },
            submitter: TestDestinationSubmitter(),
            destinations: destinations,
            configurationLoader: { _ in .dismiss },
            waitsForInitialConfiguration: true,
            interceptDraftSubmit: { _ in true }
        )
        model.loadConfigurationIfNeeded()
        await settle()
        XCTAssertEqual(dismissals, 1)
        XCTAssertFalse(model.canSubmit)
    }

    func testNotReadySheetKeepsNativeMenuForAnotherDestination() async throws {
        let destinations = TestDestinations()
        let model = makeModel(destinations) { _ in .notReady }
        model.loadConfigurationIfNeeded()
        await settle()
        let menu = try BugReportView(viewModel: model).inspect().find(ViewType.Menu.self)
        try menu.find(button: "App — Org B").tap()
        XCTAssertEqual(destinations.selected?.id, "b")
    }

    func testSwitchPreservesDraftAndCompatibleClassification() async {
        let destinations = TestDestinations()
        let model = makeModel(destinations) { _ in .ready(ReporterConfiguration(showBranding: false, reportTypes: ["Bug", "Question"])) }
        model.loadConfigurationIfNeeded()
        await settle()
        model.description = "Draft survives"
        model.bugType = "Question"
        model.severity = .high
        let image = TestHelpers.solidImage()
        model.addScreenshots([image])
        model.selectDestination("b")
        await settle()
        XCTAssertEqual(destinations.selected?.id, "b")
        XCTAssertEqual(model.description, "Draft survives")
        XCTAssertTrue(model.screenshots.first === image)
        XCTAssertEqual(model.bugType, "Question")
        XCTAssertEqual(model.severity, .high)
    }

    func testSwitchSilentlyResetsUnavailableTypeAndNewlyEnabledSeverity() async throws {
        let destinations = TestDestinations()
        let model = makeModel(destinations) { _ in
            .ready(ReporterConfiguration(
                showBranding: false,
                reportTypes: destinations.selected?.id == "a" ? ["Question"] : ["Bug"],
                severityEnabled: destinations.selected?.id == "b"
            ))
        }
        model.loadConfigurationIfNeeded()
        await settle()
        model.severity = .high
        model.selectDestination("b")
        await settle()
        XCTAssertEqual(model.bugType, "Bug")
        XCTAssertEqual(model.severity, .medium)
        XCTAssertThrowsError(try BugReportView(viewModel: model).inspect()
            .find(text: "The previous type isn't available for this app. Check the selected type."))
    }

    func testMissingDefaultAndConfigFailuresKeepDestinationControl() async {
        let destinations = TestDestinations()
        destinations.selected = nil
        var calls = 0
        var dismissals = 0
        let model = BugReportViewModel(
            onDismiss: { dismissals += 1 },
            submitter: TestDestinationSubmitter(),
            destinations: destinations,
            configurationLoader: { _ in calls += 1; return .notReady }
        )
        model.loadConfigurationIfNeeded()
        await settle()
        XCTAssertEqual(model.configurationState, .unselected)
        XCTAssertEqual(calls, 0)
        model.selectDestination("b")
        await settle()
        XCTAssertEqual(model.configurationState, .notReady)
        XCTAssertEqual(dismissals, 0)
        XCTAssertFalse(model.canSubmit)
    }

    func testFailedSelectionKeepsDestinationAndDraft() async {
        let destinations = TestDestinations()
        let model = makeModel(destinations) { _ in .ready(ReporterConfiguration(showBranding: false, reportTypes: ["Bug"])) }
        model.loadConfigurationIfNeeded()
        await settle()
        model.description = "Keep this"
        destinations.saveSucceeds = false
        model.selectDestination("b")
        XCTAssertEqual(destinations.selected?.id, "a")
        XCTAssertEqual(model.configurationState, .ready)
        XCTAssertEqual(model.description, "Keep this")
        XCTAssertTrue(model.destinationSaveFailed)
    }

    func testReversedConfigurationResponsesCannotOverwriteNewDestination() async {
        let destinations = TestDestinations()
        var first: CheckedContinuation<ReporterConfigurationResult, Never>?
        let model = makeModel(destinations) { _ in
            if destinations.selected?.id == "a" { return await withCheckedContinuation { first = $0 } }
            return .ready(ReporterConfiguration(showBranding: false, reportTypes: ["New type"]))
        }
        model.loadConfigurationIfNeeded()
        await settle()
        XCTAssertNotNil(first)
        model.selectDestination("b")
        await settle()
        first?.resume(returning: .ready(ReporterConfiguration(showBranding: true, reportTypes: ["Old type"])))
        await settle()
        XCTAssertEqual(model.reportTypes, ["New type"])
        XCTAssertFalse(model.showBranding)
    }

    func testSendingLocksDestinationUntilFailureThenAllowsSwitch() async {
        let destinations = TestDestinations()
        let submitter = TestDestinationSubmitter()
        submitter.hold = true
        let model = BugReportViewModel(onDismiss: {}, submitter: submitter, destinations: destinations)
        model.description = "Send me"
        let attempt = Task { await model.submit() }
        await settle()
        XCTAssertTrue(destinations.sending)
        model.selectDestination("b")
        XCTAssertEqual(destinations.selected?.id, "a")
        submitter.pending?.resume(throwing: URLError(.notConnectedToInternet))
        await attempt.value
        XCTAssertFalse(destinations.sending)
        model.selectDestination("b")
        await settle()
        XCTAssertEqual(destinations.selected?.id, "b")
        XCTAssertEqual(model.description, "Send me")
    }

    func testFailedMediaStaysInOrderAndRetriesForNewDestination() async throws {
        let destinations = TestDestinations()
        let preparer = DestinationVideoPreparer()
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try Data("local source".utf8).write(to: source)
        let model = BugReportViewModel(
            onDismiss: {},
            submitter: TestDestinationSubmitter(),
            videoPreparer: preparer,
            destinations: destinations,
            configurationLoader: { _ in
                .ready(ReporterConfiguration(
                    showBranding: false,
                    reportTypes: [],
                    videoAttachmentLimits: destinations.selected?.id == "a" ? nil : VideoAttachmentLimits(
                        maxSizeBytes: 1000,
                        maxDurationSeconds: 60
                    )
                ))
            }
        )
        defer { model.cleanupVideos() }
        model.loadConfigurationIfNeeded()
        await settle()
        let image = TestHelpers.solidImage()
        await model.addPickedAttachments([.video(source), .image(image)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(model.pendingAttachments.count, 2)
        XCTAssertTrue(model.screenshots.isEmpty)
        XCTAssertTrue(model.isDirty)
        XCTAssertFalse(model.canSubmit)
        model.selectDestination("b")
        await settle()
        XCTAssertTrue(model.pendingAttachments.isEmpty)
        XCTAssertEqual(model.screenshots.count, 2)
        XCTAssertTrue(model.screenshots.last === image)
        XCTAssertNotNil(model.videos[0])
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(model.canSubmit)
    }

    func testOverlongPickedVideoShowsErrorAndKeepsOnlyTheSelectedImage() async throws {
        let source = try overlongVideoSource()
        let model = BugReportViewModel(
            onDismiss: {},
            submitter: TestDestinationSubmitter(),
            videoAttachmentLimits: VideoAttachmentLimits(maxSizeBytes: 10_000_000, maxDurationSeconds: 60),
            destinations: TestDestinations()
        )
        defer { model.cleanupVideos() }
        let image = TestHelpers.solidImage()
        await model.addPickedAttachments([.video(source), .image(image)])

        let view = try BugReportView(viewModel: model).inspect()
        XCTAssertNoThrow(try view.find(text: SDKStrings.videoDurationExceeded(61, limit: 60)))
        XCTAssertThrowsError(try view.find(button: SDKStrings.destinationRemoveAttachment))
        XCTAssertTrue(model.pendingAttachments.isEmpty)
        XCTAssertEqual(model.attachmentCount, 1)
        XCTAssertTrue(model.screenshots.first === image)
        XCTAssertTrue(model.videos.isEmpty)
        XCTAssertEqual(model.remainingScreenshotSlots, 3)
        XCTAssertTrue(model.canSubmit)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testRetainedOverlongVideoIsCleanedUpOnDestinationRetry() async throws {
        let source = try overlongVideoSource()
        let destinations = TestDestinations()
        let model = BugReportViewModel(
            onDismiss: {},
            submitter: TestDestinationSubmitter(),
            destinations: destinations,
            configurationLoader: { _ in
                if destinations.selected?.id == "b" { return .ready(self.videoConfiguration(maxDuration: 60)) }
                return .ready(ReporterConfiguration(showBranding: false, reportTypes: []))
            }
        )
        defer { model.cleanupVideos() }
        model.loadConfigurationIfNeeded()
        await settle()
        let image = TestHelpers.solidImage()
        await model.addPickedAttachments([.video(source), .image(image)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(model.pendingAttachments.count, 2)

        let finished = expectation(description: "Retained video finishes retrying")
        let subscription = model.$isPreparingMedia.dropFirst().filter { !$0 }.sink { _ in finished.fulfill() }
        defer { subscription.cancel() }
        model.selectDestination("b")
        await fulfillment(of: [finished], timeout: 2)

        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(model.pendingAttachments.isEmpty)
        XCTAssertTrue(model.screenshots.first === image)
        XCTAssertTrue(model.videos.isEmpty)
        XCTAssertTrue(model.canSubmit)
        XCTAssertEqual(model.lastError?.userMessage, SDKStrings.videoDurationExceeded(61, limit: 60))
    }

    private func overlongVideoSource() throws -> URL {
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "overlong", withExtension: "mp4", subdirectory: "Fixtures"))
        return try VideoPreparation.copySelection(fixture)
    }

    func testPreparedMediaRemainsVisibleButBlocksDestinationWithSmallerLimits() async throws {
        let destinations = TestDestinations()
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try Data("local source".utf8).write(to: source)
        let model = BugReportViewModel(
            onDismiss: {},
            submitter: TestDestinationSubmitter(),
            videoPreparer: DestinationVideoPreparer(),
            destinations: destinations,
            configurationLoader: { _ in
                .ready(ReporterConfiguration(
                    showBranding: false,
                    reportTypes: [],
                    videoAttachmentLimits: VideoAttachmentLimits(
                        maxSizeBytes: 1000,
                        maxDurationSeconds: destinations.selected?.id == "a" ? 60 : 1
                    )
                ))
            }
        )
        defer { model.cleanupVideos() }
        model.loadConfigurationIfNeeded()
        await settle()
        await model.addPickedAttachments([.video(source)])
        XCTAssertTrue(model.canSubmit)
        model.selectDestination("b")
        await settle()
        XCTAssertEqual(model.screenshots.count, 1)
        XCTAssertEqual(model.incompatibleMedia, [1])
        XCTAssertFalse(model.canSubmit)
        model.removeScreenshot(at: 0)
        XCTAssertTrue(model.canSubmit)
    }

    func testRejectedSubmitBlocksSendingAndRecoversWithExplicitSelection() async throws {
        let destinations = TestDestinations()
        let submitter = TestDestinationSubmitter()
        submitter.rejection = { destinations.requiresReconnect = true; destinations.choices.removeFirst() }
        let model = BugReportViewModel(onDismiss: {}, submitter: submitter, destinations: destinations)
        model.description = "Keep rejected draft"
        await model.submit()
        XCTAssertEqual(model.configurationState, .credentialRejected)
        XCTAssertFalse(model.canSubmit)
        XCTAssertFalse(destinations.sending)
        let view = try BugReportView(viewModel: model).inspect()
        XCTAssertThrowsError(try view.find(ViewType.Menu.self))
        try view.find(button: "App — Org B").tap()
        await settle()
        XCTAssertTrue(model.canSubmit)
        XCTAssertEqual(model.description, "Keep rejected draft")
        XCTAssertEqual(destinations.selected?.id, "b")
    }

    func testDestinationChangeDuringPreparationRetriesUsingNewPolicyAndPreservesOrder() async throws {
        let destinations = TestDestinations()
        let preparer = SwitchingDestinationPreparer()
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try Data("local recording".utf8).write(to: source)
        let model = BugReportViewModel(
            onDismiss: {},
            submitter: TestDestinationSubmitter(),
            videoPreparer: preparer,
            destinations: destinations,
            configurationLoader: { _ in
                .ready(ReporterConfiguration(
                    showBranding: false,
                    reportTypes: [],
                    videoAttachmentLimits: VideoAttachmentLimits(
                        maxSizeBytes: 1000,
                        maxDurationSeconds: destinations.selected?.id == "a" ? 60 : 120
                    )
                ))
            }
        )
        defer { model.cleanupVideos() }
        model.loadConfigurationIfNeeded()
        await settle()
        let image = TestHelpers.solidImage()
        let importing = Task { await model.addPickedAttachments([.video(source), .image(image)]) }
        await settle()
        XCTAssertNotNil(preparer.first)
        model.selectDestination("b")
        await settle()
        preparer.first?.resume(throwing: VideoPreparationError.tooLong(actual: 61, limit: 60))
        await importing.value
        XCTAssertEqual(preparer.limits.map(\.maxDurationSeconds), [60, 120])
        XCTAssertEqual(model.screenshots.count, 2)
        XCTAssertTrue(model.screenshots.last === image)
        XCTAssertTrue(model.pendingAttachments.isEmpty)
        XCTAssertFalse(model.isPreparingMedia)
        XCTAssertTrue(model.canSubmit)
        XCTAssertNil(model.lastError)
    }

    func testDestinationChangeWhileLoadingPosterRetriesRejectionFromThePreviousPolicy() async throws {
        let destinations = TestDestinations()
        let preparer = SwitchingDestinationPreparer()
        let posterStarted = expectation(description: "Source poster started")
        let configurationStarted = expectation(description: "New destination configuration started")
        let preparationStarted = expectation(description: "Preparation started with the previous policy")
        var releasePoster: CheckedContinuation<Void, Never>?
        var loadNewConfiguration: CheckedContinuation<ReporterConfigurationResult, Never>?
        preparer.waitForPoster = {
            await withCheckedContinuation { continuation in
                releasePoster = continuation
                posterStarted.fulfill()
            }
        }
        preparer.onFirstPreparation = { preparationStarted.fulfill() }

        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try Data("local recording".utf8).write(to: source)
        let model = BugReportViewModel(
            onDismiss: {},
            submitter: TestDestinationSubmitter(),
            videoPreparer: preparer,
            destinations: destinations,
            configurationLoader: { _ in
                if destinations.selected?.id == "a" { return .ready(self.videoConfiguration(maxDuration: 60)) }
                return await withCheckedContinuation { continuation in
                    loadNewConfiguration = continuation
                    configurationStarted.fulfill()
                }
            }
        )
        defer { model.cleanupVideos() }
        model.loadConfigurationIfNeeded()
        await settle()
        let image = TestHelpers.solidImage()
        let importing = Task { await model.addPickedAttachments([.video(source), .image(image)]) }
        await fulfillment(of: [posterStarted], timeout: 2)
        model.selectDestination("b")
        await fulfillment(of: [configurationStarted], timeout: 2)
        releasePoster?.resume()
        await fulfillment(of: [preparationStarted], timeout: 2)
        loadNewConfiguration?.resume(returning: .ready(videoConfiguration(maxDuration: 120)))
        await settle()
        XCTAssertEqual(model.configurationState, .ready)
        preparer.first?.resume(throwing: VideoPreparationError.tooLong(actual: 61, limit: 60))
        await importing.value

        XCTAssertEqual(preparer.limits.map(\.maxDurationSeconds), [60, 120])
        XCTAssertNotNil(model.videos[0])
        XCTAssertTrue(model.screenshots.last === image)
        XCTAssertTrue(model.pendingAttachments.isEmpty)
        XCTAssertTrue(model.canSubmit)
        XCTAssertNil(model.lastError)
    }

    private func videoConfiguration(maxDuration: Double) -> ReporterConfiguration {
        ReporterConfiguration(showBranding: false, reportTypes: [],
                              videoAttachmentLimits: VideoAttachmentLimits(maxSizeBytes: 1000, maxDurationSeconds: maxDuration))
    }

    private func makeModel(_ destinations: TestDestinations,
                           loader: @escaping @MainActor (Bool) async -> ReporterConfigurationResult) -> BugReportViewModel
    {
        BugReportViewModel(onDismiss: {}, submitter: TestDestinationSubmitter(), destinations: destinations, configurationLoader: loader)
    }

    private func settle() async {
        for _ in 0 ..< 20 {
            await Task.yield()
        }
    }
}

private final class TestDestinations: ReporterDestinations {
    var choices = [ReportDestination(id: "a", label: "App — Org A"), ReportDestination(id: "b", label: "App — Org B")]
    var selected: ReportDestination? = ReportDestination(id: "a", label: "App — Org A")
    var requiresReconnect = false
    var saveSucceeds = true
    var sending = false
    func select(id: String) -> Bool {
        guard saveSucceeds, !sending, let choice = choices.first(where: { $0.id == id }) else { return false }
        selected = choice
        requiresReconnect = false
        return true
    }

    func setSending(_ sending: Bool) {
        self.sending = sending
    }
}

private final class TestDestinationSubmitter: VideoReportSubmitting {
    func submitVideoBugReport(
        description: String,
        screenshots: [PreparedScreenshot],
        videos _: [PreparedVideo],
        visualOrder _: [ReportMediaOrder],
        type: String?,
        severity: String?
    ) async throws -> ReportReceipt {
        try await submitBugReport(description: description, screenshots: screenshots, type: type, severity: severity)
    }

    var rejection: (() -> Void)?
    var hold = false
    var pending: CheckedContinuation<ReportReceipt, Error>?
    func submitBugReport(description _: String, screenshots _: [PreparedScreenshot], type _: String?,
                         severity _: String?) async throws -> ReportReceipt
    {
        if let rejection {
            rejection()
            throw BugScreenSDKError.httpError(status: 401, code: "auth.device_revoked", message: "revoked")
        }
        if hold { return try await withCheckedThrowingContinuation { pending = $0 } }
        return ReportReceipt(partialFailures: [])
    }
}

private struct DestinationVideoPreparer: VideoPreparing {
    func poster(for _: URL) async throws -> UIImage {
        TestHelpers.solidImage()
    }

    func prepare(_: URL, limits _: VideoAttachmentLimits) async throws -> PreparedVideo {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try Data("prepared".utf8).write(to: output)
        return PreparedVideo(file: output, poster: TestHelpers.solidImage(), durationSeconds: 2)
    }
}

private final class SwitchingDestinationPreparer: VideoPreparing, @unchecked Sendable {
    @MainActor var first: CheckedContinuation<PreparedVideo, Error>?
    @MainActor var limits: [VideoAttachmentLimits] = []
    @MainActor var waitForPoster: (() async -> Void)?
    @MainActor var onFirstPreparation: (() -> Void)?

    @MainActor func poster(for _: URL) async throws -> UIImage {
        await waitForPoster?()
        return TestHelpers.solidImage()
    }

    @MainActor func prepare(_ source: URL, limits: VideoAttachmentLimits) async throws -> PreparedVideo {
        self.limits.append(limits)
        if self.limits.count == 1 {
            return try await withCheckedThrowingContinuation { continuation in
                first = continuation
                onFirstPreparation?()
            }
        }
        return try await DestinationVideoPreparer().prepare(source, limits: limits)
    }
}
