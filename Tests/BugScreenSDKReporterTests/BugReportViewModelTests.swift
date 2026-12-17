@testable import BugScreenSDK
import UIKit
import XCTest

@MainActor
final class BugReportViewModelTests: XCTestCase {
    // MARK: - Auto-attach

    func testAutoAttachWhenAuthorizedAppendsScreenshot() async {
        let image = TestHelpers.solidImage()
        let permission = FakePhotosPermission(outcome: .authorized)
        let locator = FakeScreenshotLocator(result: image)
        let viewModel = makeViewModel(
            autoAttach: true,
            permission: permission,
            locator: locator
        )

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertEqual(permission.invocationCount, 1)
        XCTAssertEqual(locator.invocationCount, 1)
        XCTAssertEqual(viewModel.screenshots.count, 1)
    }

    func testAutoAttachOnlyRunsOncePerPresentation() async {
        let permission = FakePhotosPermission(outcome: .authorized)
        let locator = FakeScreenshotLocator(result: TestHelpers.solidImage())
        let viewModel = makeViewModel(
            autoAttach: true,
            permission: permission,
            locator: locator
        )

        viewModel.onAppear(presenter: UIViewController())
        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertEqual(permission.invocationCount, 1)
        XCTAssertEqual(locator.invocationCount, 1)
    }

    func testAutoAttachDeniedLeavesScreenshotsEmpty() async {
        let permission = FakePhotosPermission(outcome: .denied)
        let locator = FakeScreenshotLocator(result: TestHelpers.solidImage())
        let viewModel = makeViewModel(
            autoAttach: true,
            permission: permission,
            locator: locator
        )

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertEqual(locator.invocationCount, 0)
        XCTAssertTrue(viewModel.screenshots.isEmpty)
    }

    func testAutoAttachCancelledLeavesScreenshotsEmpty() async {
        let permission = FakePhotosPermission(outcome: .cancelled)
        let locator = FakeScreenshotLocator(result: TestHelpers.solidImage())
        let viewModel = makeViewModel(
            autoAttach: true,
            permission: permission,
            locator: locator
        )

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertEqual(locator.invocationCount, 0)
        XCTAssertTrue(viewModel.screenshots.isEmpty)
    }

    func testAutoAttachKeepsExistingScreenshotWhenLocatorReturnsNil() async {
        let permission = FakePhotosPermission(outcome: .authorized)
        let locator = FakeScreenshotLocator(result: nil)
        let existing = TestHelpers.solidImage()
        let viewModel = makeViewModel(
            screenshot: existing,
            autoAttach: true,
            permission: permission,
            locator: locator
        )

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertEqual(viewModel.screenshots.count, 1)
    }

    func testAutoAttachReplacesFallbackInsteadOfAppending() async {
        // ScreenshotObserver presents the reporter with a window-snapshot
        // fallback AND autoAttach=true. The OS screenshot from Photos should
        // upgrade the fallback in-place — not double up.
        let fallback = TestHelpers.solidImage(color: .red)
        let osScreenshot = TestHelpers.solidImage(color: .blue)
        let viewModel = makeViewModel(
            screenshot: fallback,
            autoAttach: true,
            permission: FakePhotosPermission(outcome: .authorized),
            locator: FakeScreenshotLocator(result: osScreenshot)
        )

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertEqual(viewModel.screenshots.count, 1)
        XCTAssertTrue(viewModel.screenshots.first === osScreenshot)
    }

    func testAutoAttachAppendsWhenNoFallbackPresent() async {
        // Direct screenshot detection without a fallback (e.g. presenter
        // invoked auto-attach with `screenshot: nil`) should append the OS
        // screenshot as the first attachment.
        let osScreenshot = TestHelpers.solidImage(color: .blue)
        let viewModel = makeViewModel(
            autoAttach: true,
            permission: FakePhotosPermission(outcome: .authorized),
            locator: FakeScreenshotLocator(result: osScreenshot)
        )

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertEqual(viewModel.screenshots.count, 1)
        XCTAssertTrue(viewModel.screenshots.first === osScreenshot)
    }

    func testAutoAttachSkippedWhenDisabled() async {
        let permission = FakePhotosPermission(outcome: .authorized)
        let locator = FakeScreenshotLocator(result: TestHelpers.solidImage())
        let viewModel = makeViewModel(
            autoAttach: false,
            permission: permission,
            locator: locator
        )

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertEqual(permission.invocationCount, 0)
        XCTAssertEqual(locator.invocationCount, 0)
    }

    // MARK: - Attachments

    func testAddScreenshotsCapsAtMax() {
        let viewModel = makeViewModel()
        let images = (0 ..< 6).map { _ in TestHelpers.solidImage() }
        viewModel.addScreenshots(images)
        XCTAssertEqual(viewModel.screenshots.count, BugReportViewModel.maxScreenshots)
        XCTAssertFalse(viewModel.canAddMoreScreenshots)
    }

    func testAddScreenshotsRespectsRemainingSlots() {
        let viewModel = makeViewModel()
        viewModel.addScreenshots([TestHelpers.solidImage(), TestHelpers.solidImage()])
        viewModel.addScreenshots([TestHelpers.solidImage(), TestHelpers.solidImage(), TestHelpers.solidImage()])
        XCTAssertEqual(viewModel.screenshots.count, BugReportViewModel.maxScreenshots)
    }

    func testRemoveScreenshotByIndex() {
        let viewModel = makeViewModel()
        viewModel.addScreenshots([TestHelpers.solidImage(), TestHelpers.solidImage()])
        viewModel.removeScreenshot(at: 0)
        XCTAssertEqual(viewModel.screenshots.count, 1)
        viewModel.removeScreenshot(at: 99) // out-of-bounds is a no-op
        XCTAssertEqual(viewModel.screenshots.count, 1)
    }

    func testReplaceScreenshotSwapsImageInPlace() {
        let original = TestHelpers.solidImage(color: .red)
        let edited = TestHelpers.solidImage(color: .blue)
        let viewModel = makeViewModel()
        viewModel.addScreenshots([original, TestHelpers.solidImage()])

        viewModel.replaceScreenshot(at: 0, with: edited)

        XCTAssertEqual(viewModel.screenshots.count, 2)
        XCTAssertTrue(viewModel.screenshots[0] === edited)
    }

    func testReplaceScreenshotIgnoresOutOfBounds() {
        let viewModel = makeViewModel()
        viewModel.addScreenshots([TestHelpers.solidImage()])

        viewModel.replaceScreenshot(at: 5, with: TestHelpers.solidImage(color: .blue))

        XCTAssertEqual(viewModel.screenshots.count, 1)
    }

    func testReplacingPlaceholderSlotClearsPlaceholderAndMakesFormDirty() async {
        // A markup edit on the SDK-supplied placeholder makes it user-owned:
        // the form becomes dirty and a late auto-attach must append, not
        // overwrite the edited shot.
        let fallback = TestHelpers.solidImage(color: .red)
        let edited = TestHelpers.solidImage(color: .green)
        let osScreenshot = TestHelpers.solidImage(color: .blue)
        let viewModel = makeViewModel(
            screenshot: fallback,
            autoAttach: true,
            permission: FakePhotosPermission(outcome: .authorized),
            locator: FakeScreenshotLocator(result: osScreenshot)
        )
        // The bare placeholder is not dirty.
        XCTAssertFalse(viewModel.isDirty)

        viewModel.replaceScreenshot(at: 0, with: edited)
        XCTAssertTrue(viewModel.isDirty)

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        // Placeholder was cleared, so the OS screenshot appends rather than
        // overwriting the user's edit.
        XCTAssertEqual(viewModel.screenshots.count, 2)
        XCTAssertTrue(viewModel.screenshots[0] === edited)
        XCTAssertTrue(viewModel.screenshots[1] === osScreenshot)
    }

    // MARK: - Submission

    func testSubmitSuccessInvokesOnSuccessNotOnDismiss() async {
        let response = ReportReceipt(partialFailures: [])
        let submitter = FakeBugReportSubmitter(result: .success(response))
        var dismissCount = 0
        var successCount = 0
        let viewModel = BugReportViewModel(
            onDismiss: { dismissCount += 1 },
            onSuccess: { _ in successCount += 1 },
            submitter: submitter,
            photosPermission: FakePhotosPermission(outcome: .authorized),
            screenshotLocator: FakeScreenshotLocator(result: nil)
        )
        viewModel.description = "Login button is unresponsive"

        await viewModel.submit()

        XCTAssertEqual(viewModel.submissionState, .success)
        // Hosting controller dismisses the sheet itself, then presents the
        // toast — the view model just signals success and lets the host do
        // the rest. `onDismiss` is reserved for cancel/close.
        XCTAssertEqual(successCount, 1)
        XCTAssertEqual(dismissCount, 0)
        XCTAssertNil(viewModel.lastError)
    }

    func testSubmitSurfacesPartialFailureWithOpenStringType() async {
        // bugscreen-c7e / CAP-009: a partialFailures[].type beyond the core three
        // (here "slack", a future provider) surfaces verbatim through the view model —
        // the SDK presents it rather than crashing or dropping it when a provider ships.
        let response = ReportReceipt(
            partialFailures: [
                ReportPartialFailure(type: "slack", message: "channel archived"),
            ]
        )
        let submitter = FakeBugReportSubmitter(result: .success(response))
        let viewModel = makeViewModel(submitter: submitter)
        viewModel.description = "Login button is unresponsive"

        await viewModel.submit()

        XCTAssertEqual(viewModel.submissionState, .success)
        XCTAssertEqual(viewModel.partialFailures.count, 1)
        XCTAssertEqual(viewModel.partialFailures.first?.type, "slack")
        XCTAssertEqual(viewModel.partialFailures.first?.message, "channel archived")
    }

    func testSubmitDefaultsTypeBugSeverityMedium() async {
        let submitter = FakeBugReportSubmitter()
        let viewModel = makeViewModel(submitter: submitter)
        viewModel.description = "default fields"

        await viewModel.submit()

        XCTAssertEqual(submitter.lastType, "Bug")
        XCTAssertEqual(submitter.lastSeverity, "medium")
    }

    func testSubmitForwardsSelectedTypeAndSeverity() async {
        let submitter = FakeBugReportSubmitter()
        let viewModel = makeViewModel(submitter: submitter)
        viewModel.description = "selected fields"
        viewModel.bugType = "Crash"
        viewModel.severity = .high

        await viewModel.submit()

        XCTAssertEqual(submitter.lastType, "Crash")
        XCTAssertEqual(submitter.lastSeverity, "high")
    }

    func testSubmitOmitsSeverityWhenItIsDisabled() async {
        let submitter = FakeBugReportSubmitter()
        let viewModel = makeViewModel(submitter: submitter, severityEnabled: false)
        viewModel.description = "severity is hidden"

        await viewModel.submit()

        XCTAssertNil(submitter.lastSeverity)
    }

    func testSubmitUsesFirstCustomType() async {
        let submitter = FakeBugReportSubmitter()
        let viewModel = makeViewModel(
            submitter: submitter,
            reportTypes: ["Question", "Suggestion"]
        )
        viewModel.description = "custom fields"

        await viewModel.submit()

        XCTAssertEqual(submitter.lastType, "Question")
    }

    func testSubmitOmitsTypeWhenThereAreNoOptions() async {
        let submitter = FakeBugReportSubmitter()
        let viewModel = makeViewModel(submitter: submitter, reportTypes: [])
        viewModel.description = "no type field"

        await viewModel.submit()

        XCTAssertNil(submitter.lastType)
    }

    func testSubmitForwardsScreenshots() async {
        let submitter = FakeBugReportSubmitter()
        let viewModel = makeViewModel(submitter: submitter)
        viewModel.description = "with attachments"
        viewModel.addScreenshots([TestHelpers.solidImage(), TestHelpers.solidImage()])

        await viewModel.submit()

        XCTAssertEqual(submitter.lastScreenshots.count, 2)
    }

    func testSubmitMapsSDKErrorToErrorState() async {
        let submitter = FakeBugReportSubmitter(
            result: .failure(BugScreenSDKError.apiError("Backend exploded"))
        )
        let viewModel = makeViewModel(submitter: submitter)
        viewModel.description = "Crash"

        await viewModel.submit()

        XCTAssertEqual(viewModel.submissionState, .error)
        guard case .apiError = viewModel.lastError else {
            return XCTFail("Expected .apiError, got \(String(describing: viewModel.lastError))")
        }
    }

    func testSubmitMapsUnknownErrorToErrorState() async {
        struct DummyError: Error {}
        let submitter = FakeBugReportSubmitter(result: .failure(DummyError()))
        let viewModel = makeViewModel(submitter: submitter)
        viewModel.description = "Crash"

        await viewModel.submit()

        XCTAssertEqual(viewModel.submissionState, .error)
        XCTAssertNotNil(viewModel.lastError)
    }

    func testSubmitRejectsEmptyDescriptionWithoutCallingSubmitter() async {
        let submitter = FakeBugReportSubmitter(result: .failure(BugScreenSDKError.encodingError))
        let viewModel = makeViewModel(submitter: submitter)
        viewModel.description = "   \n"

        await viewModel.submit()

        XCTAssertEqual(submitter.invocationCount, 0)
        XCTAssertEqual(viewModel.descriptionValidationMessage, SDKStrings.validationDescriptionRequired)
        XCTAssertEqual(viewModel.submissionState, .idle)
        XCTAssertNil(viewModel.lastError)
    }

    // MARK: - isDirty

    func testIsDirtyFalseOnEmptyForm() {
        let viewModel = makeViewModel()
        XCTAssertFalse(viewModel.isDirty)
    }

    func testIsDirtyTrueWhenDescriptionHasContent() {
        let viewModel = makeViewModel()
        viewModel.description = "broken"
        XCTAssertTrue(viewModel.isDirty)
    }

    func testIsDirtyFalseForWhitespaceOnlyDescription() {
        let viewModel = makeViewModel()
        viewModel.description = "   \n\t  "
        XCTAssertFalse(viewModel.isDirty)
    }

    func testIsDirtyTrueWhenScreenshotPresentWithoutAutoAttach() {
        // Without autoAttach the supplied screenshot is a deliberate user
        // attachment, so the form is dirty even with no typed description.
        let viewModel = makeViewModel(screenshot: TestHelpers.solidImage(), autoAttach: false)
        XCTAssertTrue(viewModel.isDirty)
    }

    func testIsDirtyFalseWhenOnlyAutoAttachPlaceholderPresent() {
        // Auto-attached placeholder shouldn't count — dismissing here loses
        // nothing the user typed or chose.
        let viewModel = makeViewModel(screenshot: TestHelpers.solidImage(), autoAttach: true)
        XCTAssertFalse(viewModel.isDirty)
    }

    func testIsDirtyFalseAfterAutoAttachUpgradeLands() async {
        // ScreenshotObserver presents a fallback + autoAttach. The OS-Photos
        // upgrade replaces the fallback in place. The upgraded slot is still
        // SDK-provided, so the form must remain clean.
        let fallback = TestHelpers.solidImage(color: .red)
        let osScreenshot = TestHelpers.solidImage(color: .blue)
        let viewModel = makeViewModel(
            screenshot: fallback,
            autoAttach: true,
            permission: FakePhotosPermission(outcome: .authorized),
            locator: FakeScreenshotLocator(result: osScreenshot)
        )

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertTrue(viewModel.screenshots.first === osScreenshot)
        XCTAssertFalse(viewModel.isDirty)
    }

    func testIsDirtyFalseAfterAutoAttachAppendsFromEmpty() async {
        // autoAttach=true with no initial fallback: the OS screenshot is
        // appended fresh. It's still SDK-provided, so the form stays clean
        // until the user types or adds their own attachment.
        let osScreenshot = TestHelpers.solidImage(color: .blue)
        let viewModel = makeViewModel(
            autoAttach: true,
            permission: FakePhotosPermission(outcome: .authorized),
            locator: FakeScreenshotLocator(result: osScreenshot)
        )

        viewModel.onAppear(presenter: UIViewController())
        await flushMainTasks()

        XCTAssertEqual(viewModel.screenshots.count, 1)
        XCTAssertFalse(viewModel.isDirty)
    }

    func testIsDirtyTrueAfterUserAddsExtraScreenshot() {
        let viewModel = makeViewModel(screenshot: TestHelpers.solidImage(), autoAttach: true)
        viewModel.addScreenshots([TestHelpers.solidImage()])
        XCTAssertTrue(viewModel.isDirty)
    }

    func testIsDirtyFalseAfterUserRemovesAutoAttachPlaceholder() {
        // Removing the placeholder leaves an empty form — still clean.
        let viewModel = makeViewModel(screenshot: TestHelpers.solidImage(), autoAttach: true)
        viewModel.removeScreenshot(at: 0)
        XCTAssertFalse(viewModel.isDirty)
    }

    // MARK: - Runtime configuration readiness

    func testAutomaticRecoveryAppliesOnlyToTheStillOpenReporter() async {
        for dismissed in [false, true] {
            var resume: CheckedContinuation<ReporterConfigurationResult, Never>?
            let waiting = expectation(description: "Waiting for recovery")
            let image = TestHelpers.solidImage()
            let viewModel = BugReportViewModel(
                screenshot: image,
                onDismiss: {},
                submitter: FakeBugReportSubmitter(),
                configurationLoader: { _ in .unavailable },
                configurationRecovery: {
                    await withCheckedContinuation {
                        resume = $0
                        waiting.fulfill()
                    }
                }
            )
            viewModel.loadConfigurationIfNeeded()
            await fulfillment(of: [waiting], timeout: 2)
            XCTAssertEqual(viewModel.configurationState, .error)
            if dismissed { viewModel.cleanupVideos() }
            resume?.resume(returning: .ready(ReporterConfiguration(showBranding: true, reportTypes: ["Question"])))
            await flushMainTasks()
            XCTAssertEqual(viewModel.configurationState, dismissed ? .error : .ready)
            if !dismissed {
                XCTAssertEqual(viewModel.bugType, "Question")
                XCTAssertTrue(viewModel.screenshots.first === image)
            }
        }
    }

    func testConfigurationFailureThenRetryUsesFreshResult() async {
        var recovery: CheckedContinuation<ReporterConfigurationResult, Never>?
        let waiting = expectation(description: "Observing automatic recovery")
        let image = TestHelpers.solidImage()
        var forced: [Bool] = []
        let viewModel = BugReportViewModel(
            screenshot: image,
            onDismiss: {},
            submitter: FakeBugReportSubmitter(),
            configurationLoader: { forceRefresh in
                forced.append(forceRefresh)
                if forceRefresh {
                    return .ready(ReporterConfiguration(
                        showBranding: true,
                        reportTypes: ["Question"]
                    ))
                }
                return .unavailable
            },
            configurationRecovery: {
                await withCheckedContinuation {
                    recovery = $0
                    waiting.fulfill()
                }
            }
        )

        viewModel.loadConfigurationIfNeeded()
        await fulfillment(of: [waiting], timeout: 2)
        XCTAssertEqual(viewModel.configurationState, .error)
        XCTAssertTrue(viewModel.reportTypes.isEmpty)

        viewModel.retryConfiguration()
        await flushMainTasks()
        XCTAssertEqual(viewModel.configurationState, .ready)
        recovery?.resume(returning: .unavailable)
        await flushMainTasks()
        XCTAssertTrue(viewModel.screenshots.first === image)
        XCTAssertEqual(forced, [false, true])
        XCTAssertEqual(viewModel.configurationState, .ready)
        XCTAssertEqual(viewModel.reportTypes, ["Question"])
        XCTAssertEqual(viewModel.bugType, "Question")
        XCTAssertTrue(viewModel.showBranding)
    }

    func testConfigurationLoadingAndErrorRemainDismissibleWithSuppliedCapture() async {
        let viewModel = BugReportViewModel(
            screenshot: TestHelpers.solidImage(),
            onDismiss: {},
            submitter: FakeBugReportSubmitter(),
            configurationLoader: { _ in .unavailable }
        )

        XCTAssertEqual(viewModel.configurationState, .loading)
        XCTAssertTrue(viewModel.canDismissWithoutConfirmation)
        viewModel.loadConfigurationIfNeeded()
        await flushMainTasks()
        XCTAssertEqual(viewModel.configurationState, .error)
        XCTAssertTrue(viewModel.canDismissWithoutConfirmation)
    }

    // MARK: - Helpers

    private func makeViewModel(
        screenshot: UIImage? = nil,
        autoAttach: Bool = false,
        submitter: BugReportSubmitting = FakeBugReportSubmitter(),
        permission: PhotosPermissionRequesting = FakePhotosPermission(outcome: .authorized),
        locator: ScreenshotLocating = FakeScreenshotLocator(result: nil),
        reportTypes: [String] = defaultReportTypes,
        severityEnabled: Bool = true
    ) -> BugReportViewModel {
        BugReportViewModel(
            screenshot: screenshot,
            autoAttach: autoAttach,
            onDismiss: {},
            submitter: submitter,
            photosPermission: permission,
            screenshotLocator: locator,
            reportTypes: reportTypes,
            severityEnabled: severityEnabled
        )
    }

    private func flushMainTasks(times: Int = 8) async {
        for _ in 0 ..< times {
            await Task.yield()
        }
    }
}

// MARK: - Fakes

private final class FakeBugReportSubmitter: BugReportSubmitting {
    var result: Result<ReportReceipt, Error>
    private(set) var invocationCount = 0
    private(set) var lastDescription: String?
    private(set) var lastScreenshots: [PreparedScreenshot] = []
    private(set) var lastType: String?
    private(set) var lastSeverity: String?

    init(result: Result<ReportReceipt, Error> = .success(
        ReportReceipt(partialFailures: [])
    )) {
        self.result = result
    }

    func submitBugReport(
        description: String,
        screenshots: [PreparedScreenshot],
        type: String?,
        severity: String?
    ) async throws -> ReportReceipt {
        invocationCount += 1
        lastDescription = description
        lastScreenshots = screenshots
        lastType = type
        lastSeverity = severity
        return try result.get()
    }
}

private final class FakePhotosPermission: PhotosPermissionRequesting {
    var outcome: PhotosPermissionCoordinator.Outcome
    private(set) var invocationCount = 0

    init(outcome: PhotosPermissionCoordinator.Outcome) {
        self.outcome = outcome
    }

    @MainActor
    func ensureAccess(
        presenter _: UIViewController,
        completion: @escaping (PhotosPermissionCoordinator.Outcome) -> Void
    ) {
        invocationCount += 1
        completion(outcome)
    }
}

private final class FakeScreenshotLocator: ScreenshotLocating {
    var result: UIImage?
    private(set) var invocationCount = 0

    init(result: UIImage?) {
        self.result = result
    }

    func findLatestScreenshot(
        since _: Date,
        completion: @escaping (UIImage?) -> Void
    ) {
        invocationCount += 1
        completion(result)
    }
}
