import UIKit
import XCTest
@testable import ProgressHUD

final class ProgressHUDBannerTests: XCTestCase {

	private var testWindow: UIWindow!
	private var previousMainWindow: UIWindow?
	private var previousWindowProvider: (() -> UIWindow?)!

	override func setUp() {
		super.setUp()
		previousMainWindow = ProgressHUD.shared.main
		previousWindowProvider = ProgressHUD.shared.windowProvider

		testWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
		testWindow.isHidden = false
		ProgressHUD.window = testWindow
		ProgressHUD.shared.windowProvider = { [weak self] in self?.testWindow }
		cleanUpActiveBanner()
	}

	override func tearDown() {
		cleanUpActiveBanner()
		ProgressHUD.shared.windowProvider = previousWindowProvider
		ProgressHUD.shared.main = previousMainWindow
		testWindow = nil
		super.tearDown()
	}

	private func cleanUpActiveBanner() {
		if ProgressHUD.shared.viewBanner != nil {
			ProgressHUD.bannerHide()
			waitUntil(timeout: 1.5) {
				ProgressHUD.shared.viewBanner == nil
			}
		}
		flushMainQueue()
	}

	private func flushMainQueue() {
		let expectation = expectation(description: "flush main queue")
		DispatchQueue.main.async {
			expectation.fulfill()
		}
		wait(for: [expectation], timeout: 1.0)
	}

	private func waitUntil(timeout: TimeInterval = 1.5, condition: () -> Bool) {
		let deadline = Date().addingTimeInterval(timeout)
		while !condition() && Date() < deadline {
			RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
		}
	}

	// MARK: - 1. 1.1.0 Source Compatibility

	func testLegacy110SignaturesAndTrailingClosureCompatibility() {
		// Exact Void function-type checks for 1.1.0 APIs.
		let showLoading: (String?, String?) -> Void = ProgressHUD.bannerLoading
		let hideAll: () -> Void = ProgressHUD.bannerHide
		let showBasic: (String?, String?, TimeInterval) -> Void = ProgressHUD.banner
		let showSuccess: (String?, String?, TimeInterval) -> Void = ProgressHUD.bannerSuccess
		let showError: (String?, String?, TimeInterval) -> Void = ProgressHUD.bannerError
		let showWarning: (String?, String?, TimeInterval) -> Void = ProgressHUD.bannerWarning
		let showInfo: (String?, String?, TimeInterval) -> Void = ProgressHUD.bannerInfo

		_ = (showBasic, showSuccess, showError, showWarning, showInfo)

		// Single trailing closure on 1.1.0 bannerCustom must still bind to onAction.
		var actionFired = false
		ProgressHUD.bannerCustom("Legacy trailing closure", actionTitle: "Retry", delay: 0) {
			actionFired = true
		}
		flushMainQueue()
		XCTAssertNotNil(ProgressHUD.shared.viewBanner)

		ProgressHUD.shared.handleBannerActionTap()
		waitUntil(timeout: 1.5) { ProgressHUD.shared.viewBanner == nil }
		XCTAssertTrue(actionFired)

		showLoading("Loading...", nil)
		flushMainQueue()
		XCTAssertNotNil(ProgressHUD.shared.viewBanner)

		hideAll()
		waitUntil(timeout: 1.5) { ProgressHUD.shared.viewBanner == nil }
		XCTAssertNil(ProgressHUD.shared.viewBanner)
	}

	// MARK: - 2. Handle-Based Targeted Dismiss

	func testTargetedDismissBannerDoesNotDismissNewerBanner() {
		let firstShown = expectation(description: "first shown")
		let firstDismissed = expectation(description: "first dismissed")
		let secondShown = expectation(description: "second shown")
		var secondDismissCount = 0

		let firstHandle = ProgressHUD.presentBanner(
			"First message",
			title: "First",
			delay: 0,
			onShown: { firstShown.fulfill() },
			onDismissed: { firstDismissed.fulfill() }
		)
		wait(for: [firstShown], timeout: 1.5)

		let secondHandle = ProgressHUD.presentBanner(
			"Second message",
			title: "Second",
			delay: 0,
			onShown: { secondShown.fulfill() },
			onDismissed: { secondDismissCount += 1 }
		)
		wait(for: [firstDismissed, secondShown], timeout: 1.5)

		XCTAssertNotEqual(firstHandle, secondHandle)
		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, secondHandle)

		// Dismissing the stale first handle must NOT dismiss the newer second banner.
		ProgressHUD.dismissBanner(firstHandle)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, secondHandle)
		XCTAssertNotNil(ProgressHUD.shared.viewBanner)
		XCTAssertEqual(secondDismissCount, 0)

		// Dismissing the active second handle dismisses it cleanly.
		ProgressHUD.dismissBanner(secondHandle)
		waitUntil(timeout: 1.5) {
			ProgressHUD.shared.viewBanner == nil
		}

		XCTAssertNil(ProgressHUD.shared.activeBannerHandle)
		XCTAssertEqual(secondDismissCount, 1)
	}

	func testStaleHandleDoesNotDismissLegacyBanner() {
		let shownExp = expectation(description: "first shown")
		let dismissedExp = expectation(description: "first dismissed")
		let handle = ProgressHUD.presentBanner(
			"Handle banner",
			delay: 0,
			onShown: { shownExp.fulfill() },
			onDismissed: { dismissedExp.fulfill() }
		)
		wait(for: [shownExp], timeout: 1.5)

		ProgressHUD.bannerInfo("Newer legacy banner", delay: 0)
		wait(for: [dismissedExp], timeout: 1.5)
		flushMainQueue()

		let legacyBannerView = ProgressHUD.shared.viewBanner
		XCTAssertNotNil(legacyBannerView)

		ProgressHUD.dismissBanner(handle)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertTrue(ProgressHUD.shared.viewBanner === legacyBannerView)
	}

	// MARK: - 3. Pre-Presentation & Reentrant Cancellation

	func testPrePresentationCancellationSkipsPresentationAndFiresOnDismissedOnce() {
		let existingShown = expectation(description: "existing shown")
		let existingHandle = ProgressHUD.presentBanner(
			"Existing banner",
			delay: 0,
			onShown: { existingShown.fulfill() }
		)
		wait(for: [existingShown], timeout: 1.5)

		var shownCount = 0
		var dismissedCount = 0
		let cancelledDismissed = expectation(description: "cancelled dismissed")

		let cancelledHandle = ProgressHUD.presentBanner(
			"Cancelled before display",
			delay: 0,
			onShown: { shownCount += 1 },
			onDismissed: {
				dismissedCount += 1
				cancelledDismissed.fulfill()
			}
		)
		// Dismiss synchronously before queued main-thread presentation runs.
		ProgressHUD.dismissBanner(cancelledHandle)
		// Idempotent on duplicate calls.
		ProgressHUD.dismissBanner(cancelledHandle)

		wait(for: [cancelledDismissed], timeout: 1.5)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(shownCount, 0)
		XCTAssertEqual(dismissedCount, 1)
		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, existingHandle)
		XCTAssertNotNil(ProgressHUD.shared.viewBanner)
		XCTAssertFalse(ProgressHUD.hasPendingCancelledBannerHandles)
	}

	func testOffMainDismissBannerCancelsWithoutTouchingUIKitSynchronously() {
		var shownCount = 0
		var dismissedCount = 0
		let dismissedExp = expectation(description: "background cancelled dismissed")

		let handle = ProgressHUD.presentBanner(
			"Background cancelled",
			delay: 0,
			onShown: { shownCount += 1 },
			onDismissed: {
				dismissedCount += 1
				dismissedExp.fulfill()
			}
		)

		let syncCancelDone = DispatchSemaphore(value: 0)
		DispatchQueue.global(qos: .userInitiated).async {
			XCTAssertFalse(Thread.isMainThread)
			ProgressHUD.dismissBanner(handle)
			syncCancelDone.signal()
		}
		syncCancelDone.wait()

		wait(for: [dismissedExp], timeout: 1.5)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(shownCount, 0)
		XCTAssertEqual(dismissedCount, 1)
		XCTAssertNil(ProgressHUD.shared.viewBanner)
		XCTAssertFalse(ProgressHUD.hasPendingCancelledBannerHandles)
	}

	func testReentrantCancellationInsideOnDismissedPreventsNextBannerPresentation() {
		let firstShown = expectation(description: "first shown")
		let secondDismissed = expectation(description: "second dismissed")
		var secondHandleBox: ProgressHUD.BannerHandle?
		var secondShownCount = 0
		var secondDismissedCount = 0

		ProgressHUD.presentBanner(
			"Banner A",
			delay: 0,
			onShown: { firstShown.fulfill() },
			onDismissed: {
				if let nextHandle = secondHandleBox {
					ProgressHUD.dismissBanner(nextHandle)
				}
			}
		)
		wait(for: [firstShown], timeout: 1.5)

		let secondHandle = ProgressHUD.presentBanner(
			"Banner B cancelled by A.onDismissed",
			delay: 0,
			onShown: { secondShownCount += 1 },
			onDismissed: {
				secondDismissedCount += 1
				secondDismissed.fulfill()
			}
		)
		secondHandleBox = secondHandle

		wait(for: [secondDismissed], timeout: 1.5)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(secondShownCount, 0)
		XCTAssertEqual(secondDismissedCount, 1)
		XCTAssertNil(ProgressHUD.shared.viewBanner)
		XCTAssertNil(ProgressHUD.shared.activeBannerHandle)
		XCTAssertFalse(ProgressHUD.hasPendingCancelledBannerHandles)
	}

	func testMissingWindowFiresOnDismissedOnceWithoutOnShown() {
		ProgressHUD.shared.main = nil
		ProgressHUD.shared.windowProvider = { nil }
		var shownCount = 0
		var dismissedCount = 0
		let dismissedExp = expectation(description: "missing window dismissed")

		ProgressHUD.presentBanner(
			"No window available",
			title: "Notice",
			delay: 0,
			onShown: { shownCount += 1 },
			onDismissed: {
				dismissedCount += 1
				dismissedExp.fulfill()
			}
		)

		wait(for: [dismissedExp], timeout: 1.5)
		XCTAssertEqual(shownCount, 0)
		XCTAssertEqual(dismissedCount, 1)
		XCTAssertNil(ProgressHUD.shared.viewBanner)
	}

	// MARK: - 4. Body Tap vs Action Button & Gesture Delegate

	func testBodyTapFiresOnTapAndDismissesWithoutDoubleFiring() {
		let shownExp = expectation(description: "shown")
		let dismissedExp = expectation(description: "dismissed")
		var tapCount = 0
		var actionCount = 0

		ProgressHUD.presentBanner(
			"Tap body",
			title: "Notice",
			actionTitle: "Action",
			showCloseButton: true,
			delay: 0,
			onAction: { actionCount += 1 },
			onTap: { tapCount += 1 },
			onShown: { shownExp.fulfill() },
			onDismissed: { dismissedExp.fulfill() }
		)
		wait(for: [shownExp], timeout: 1.5)

		let tapGesture = ProgressHUD.shared.viewBanner?.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }.first
		XCTAssertNotNil(tapGesture)
		XCTAssertTrue(tapGesture?.delegate === ProgressHUD.shared)

		ProgressHUD.shared.handleBannerBodyTap()
		ProgressHUD.shared.handleBannerBodyTap()

		wait(for: [dismissedExp], timeout: 1.5)

		XCTAssertEqual(tapCount, 1)
		XCTAssertEqual(actionCount, 0)
		XCTAssertNil(ProgressHUD.shared.viewBanner)
	}

	func testActionButtonFiresOnActionWithoutTriggeringOnTap() {
		let shownExp = expectation(description: "shown")
		let dismissedExp = expectation(description: "dismissed")
		var tapCount = 0
		var actionCount = 0

		ProgressHUD.presentBanner(
			"Actionable",
			title: "Alert",
			actionTitle: "Open",
			showCloseButton: true,
			delay: 0,
			onAction: { actionCount += 1 },
			onTap: { tapCount += 1 },
			onShown: { shownExp.fulfill() },
			onDismissed: { dismissedExp.fulfill() }
		)
		wait(for: [shownExp], timeout: 1.5)

		guard let actionButton = ProgressHUD.shared.bannerActionButton else {
			return XCTFail("Expected action button")
		}
		let actions = actionButton.actions(forTarget: ProgressHUD.shared, forControlEvent: .touchUpInside) ?? []
		XCTAssertEqual(actions, ["handleBannerActionTap"])

		ProgressHUD.shared.handleBannerActionTap()
		ProgressHUD.shared.handleBannerActionTap()

		wait(for: [dismissedExp], timeout: 1.5)

		XCTAssertEqual(actionCount, 1)
		XCTAssertEqual(tapCount, 0)
	}

	func testGestureDelegateExcludesUIControlAndControlDescendantTouches() {
		let shownExp = expectation(description: "shown")
		ProgressHUD.presentBanner(
			"Message",
			actionTitle: "Go",
			showCloseButton: true,
			delay: 0,
			onAction: {},
			onTap: {},
			onShown: { shownExp.fulfill() }
		)
		wait(for: [shownExp], timeout: 1.5)

		guard let tapGesture = ProgressHUD.shared.viewBanner?.gestureRecognizers?.first,
			  let actionButton = ProgressHUD.shared.bannerActionButton,
			  let closeButton = ProgressHUD.shared.bannerCloseButton else {
			return XCTFail("Expected gesture recognizer, action button, and close button")
		}

		let nestedControlChild = UIView()
		actionButton.addSubview(nestedControlChild)

		let actionTouch = StubTouch(stubView: actionButton)
		let nestedTouch = StubTouch(stubView: nestedControlChild)
		let closeTouch = StubTouch(stubView: closeButton)
		let bodyTouch = StubTouch(stubView: ProgressHUD.shared.labelBannerMessage)

		XCTAssertFalse(ProgressHUD.shared.gestureRecognizer(tapGesture, shouldReceive: actionTouch))
		XCTAssertFalse(ProgressHUD.shared.gestureRecognizer(tapGesture, shouldReceive: nestedTouch))
		XCTAssertFalse(ProgressHUD.shared.gestureRecognizer(tapGesture, shouldReceive: closeTouch))
		XCTAssertTrue(ProgressHUD.shared.gestureRecognizer(tapGesture, shouldReceive: bodyTouch))
	}

	func testBodyTapWithoutOnTapAndActionTapWithoutOnActionDoNotFireOnShownEarly() {
		var bodyShownCount = 0
		let bodyDismissedExp = expectation(description: "body dismissed")
		let handle1 = ProgressHUD.BannerHandle()
		ProgressHUD.shared.showCustomBanner(
			handle: handle1,
			title: nil,
			message: "Dismiss on tap",
			icon: nil,
			iconTintColor: nil,
			actionTitle: nil,
			actionTintColor: nil,
			showCloseButton: false,
			delay: 0,
			topOffset: nil,
			onAction: nil,
			onTap: nil,
			onShown: { bodyShownCount += 1 },
			onDismissed: { bodyDismissedExp.fulfill() }
		)
		ProgressHUD.shared.handleBannerBodyTap()
		wait(for: [bodyDismissedExp], timeout: 1.5)
		XCTAssertEqual(bodyShownCount, 0)

		var actionShownCount = 0
		let actionDismissedExp = expectation(description: "action dismissed")
		let handle2 = ProgressHUD.BannerHandle()
		ProgressHUD.shared.showCustomBanner(
			handle: handle2,
			title: nil,
			message: "Action without handler",
			icon: nil,
			iconTintColor: nil,
			actionTitle: "Noop",
			actionTintColor: nil,
			showCloseButton: false,
			delay: 0,
			topOffset: nil,
			onAction: nil,
			onTap: nil,
			onShown: { actionShownCount += 1 },
			onDismissed: { actionDismissedExp.fulfill() }
		)
		ProgressHUD.shared.handleBannerActionTap()
		wait(for: [actionDismissedExp], timeout: 1.5)
		XCTAssertEqual(actionShownCount, 0)
	}

	// MARK: - 5. onShown & onDismissed Lifecycle & Visibility Guarantees

	func testOnShownFiresImmediatelyBeforeOnTapWhenTappedDuringFadeIn() {
		var events: [String] = []
		var wasAlreadyHidingDuringOnShown = false
		let dismissedExp = expectation(description: "dismissed")

		let handle = ProgressHUD.BannerHandle()
		ProgressHUD.shared.showCustomBanner(
			handle: handle,
			title: "Early Tap",
			message: "Tap during fade-in",
			icon: nil,
			iconTintColor: nil,
			actionTitle: nil,
			actionTintColor: nil,
			showCloseButton: false,
			delay: 0,
			topOffset: nil,
			onAction: nil,
			onTap: { events.append("onTap") },
			onShown: {
				wasAlreadyHidingDuringOnShown = ProgressHUD.shared.isHidingBanner
				events.append("onShown")
			},
			onDismissed: {
				events.append("onDismissed")
				dismissedExp.fulfill()
			}
		)

		ProgressHUD.shared.handleBannerBodyTap()
		wait(for: [dismissedExp], timeout: 1.5)
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertTrue(wasAlreadyHidingDuringOnShown)
		XCTAssertEqual(events.filter { $0 == "onShown" }.count, 1)
		XCTAssertEqual(events.filter { $0 == "onTap" }.count, 1)
		XCTAssertEqual(events.filter { $0 == "onDismissed" }.count, 1)
		XCTAssertEqual(events.first, "onShown")
		XCTAssertLessThan(events.firstIndex(of: "onShown")!, events.firstIndex(of: "onTap")!)
	}

	func testOnShownFiresImmediatelyBeforeOnActionWhenTappedDuringFadeIn() {
		var events: [String] = []
		var wasAlreadyHidingDuringOnShown = false
		let dismissedExp = expectation(description: "dismissed")

		let handle = ProgressHUD.BannerHandle()
		ProgressHUD.shared.showCustomBanner(
			handle: handle,
			title: "Early Action",
			message: "Action during fade-in",
			icon: nil,
			iconTintColor: nil,
			actionTitle: "Open",
			actionTintColor: nil,
			showCloseButton: false,
			delay: 0,
			topOffset: nil,
			onAction: { events.append("onAction") },
			onTap: { events.append("onTap") },
			onShown: {
				wasAlreadyHidingDuringOnShown = ProgressHUD.shared.isHidingBanner
				events.append("onShown")
			},
			onDismissed: {
				events.append("onDismissed")
				dismissedExp.fulfill()
			}
		)

		ProgressHUD.shared.handleBannerActionTap()
		wait(for: [dismissedExp], timeout: 1.5)
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertTrue(wasAlreadyHidingDuringOnShown)
		XCTAssertEqual(events.filter { $0 == "onShown" }.count, 1)
		XCTAssertEqual(events.filter { $0 == "onAction" }.count, 1)
		XCTAssertEqual(events.filter { $0 == "onTap" }.count, 0)
		XCTAssertEqual(events.filter { $0 == "onDismissed" }.count, 1)
		XCTAssertEqual(events.first, "onShown")
		XCTAssertLessThan(events.firstIndex(of: "onShown")!, events.firstIndex(of: "onAction")!)
	}

	func testOnShownNeverFiresWhenReplacedBeforeEntranceCompletes() {
		var firstShownCount = 0
		var firstDismissedCount = 0
		var secondShownCount = 0
		var secondDismissedCount = 0
		let secondShownExp = expectation(description: "second shown")

		let handleA = ProgressHUD.BannerHandle()
		ProgressHUD.shared.showCustomBanner(
			handle: handleA,
			title: "A",
			message: "Banner A",
			icon: nil,
			iconTintColor: nil,
			actionTitle: nil,
			actionTintColor: nil,
			showCloseButton: false,
			delay: 0,
			topOffset: nil,
			onAction: nil,
			onTap: nil,
			onShown: { firstShownCount += 1 },
			onDismissed: { firstDismissedCount += 1 }
		)

		let handleB = ProgressHUD.BannerHandle()
		ProgressHUD.shared.showCustomBanner(
			handle: handleB,
			title: "B",
			message: "Banner B",
			icon: nil,
			iconTintColor: nil,
			actionTitle: nil,
			actionTintColor: nil,
			showCloseButton: false,
			delay: 0,
			topOffset: nil,
			onAction: nil,
			onTap: nil,
			onShown: {
				secondShownCount += 1
				secondShownExp.fulfill()
			},
			onDismissed: { secondDismissedCount += 1 }
		)

		wait(for: [secondShownExp], timeout: 1.5)
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(firstShownCount, 0)
		XCTAssertEqual(firstDismissedCount, 1)
		XCTAssertEqual(secondShownCount, 1)
		XCTAssertEqual(secondDismissedCount, 0)
		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, handleB)
	}

	func testOnShownNeverFiresWhenDismissedBeforeEntranceCompletes() {
		var shownCount = 0
		var dismissedCount = 0
		let dismissedExp = expectation(description: "dismissed")

		let handle = ProgressHUD.BannerHandle()
		ProgressHUD.shared.showCustomBanner(
			handle: handle,
			title: "Dismissed Early",
			message: "Hidden before fade-in finishes",
			icon: nil,
			iconTintColor: nil,
			actionTitle: nil,
			actionTintColor: nil,
			showCloseButton: false,
			delay: 0,
			topOffset: nil,
			onAction: nil,
			onTap: nil,
			onShown: { shownCount += 1 },
			onDismissed: {
				dismissedCount += 1
				dismissedExp.fulfill()
			}
		)

		ProgressHUD.shared.hideBannerIfMatching(handle)
		wait(for: [dismissedExp], timeout: 1.5)
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(shownCount, 0)
		XCTAssertEqual(dismissedCount, 1)
	}

	func testReplacementDuringHideAnimationDoesNotDoubleFireOnDismissedOrTouchNextBanner() {
		let firstShown = expectation(description: "first shown")
		let secondShown = expectation(description: "second shown")
		var firstDismissedCount = 0
		var secondDismissedCount = 0

		let handleA = ProgressHUD.presentBanner(
			"Banner A",
			delay: 0,
			onShown: { firstShown.fulfill() },
			onDismissed: { firstDismissedCount += 1 }
		)
		wait(for: [firstShown], timeout: 1.5)

		ProgressHUD.shared.hideBannerIfMatching(handleA)
		let handleB = ProgressHUD.BannerHandle()
		ProgressHUD.shared.showCustomBanner(
			handle: handleB,
			title: nil,
			message: "Banner B",
			icon: nil,
			iconTintColor: nil,
			actionTitle: nil,
			actionTintColor: nil,
			showCloseButton: false,
			delay: 0,
			topOffset: nil,
			onAction: nil,
			onTap: nil,
			onShown: { secondShown.fulfill() },
			onDismissed: { secondDismissedCount += 1 }
		)

		wait(for: [secondShown], timeout: 1.5)
		RunLoop.current.run(until: Date().addingTimeInterval(0.35))

		XCTAssertEqual(firstDismissedCount, 1)
		XCTAssertEqual(secondDismissedCount, 0)
		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, handleB)
		XCTAssertNotNil(ProgressHUD.shared.viewBanner)
	}

	func testOffscreenTopOffsetSuppressesOnShown() {
		var shownCount = 0
		var tapCount = 0
		let dismissedExp = expectation(description: "offscreen dismissed")

		ProgressHUD.presentBanner(
			"Offscreen banner",
			delay: 0,
			topOffset: 2000,
			onTap: { tapCount += 1 },
			onShown: { shownCount += 1 },
			onDismissed: { dismissedExp.fulfill() }
		)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.35))

		XCTAssertNotNil(ProgressHUD.shared.viewBanner)
		XCTAssertEqual(shownCount, 0)

		// Programmatic tap on an offscreen banner must also not falsely emit onShown.
		ProgressHUD.shared.handleBannerBodyTap()
		wait(for: [dismissedExp], timeout: 1.5)
		XCTAssertEqual(shownCount, 0)
		XCTAssertEqual(tapCount, 1)
	}

	func testHiddenWindowSuppressesOnShown() {
		testWindow.isHidden = true
		var shownCount = 0

		ProgressHUD.presentBanner(
			"Hidden window banner",
			delay: 0,
			onShown: { shownCount += 1 }
		)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.35))

		XCTAssertNotNil(ProgressHUD.shared.viewBanner)
		XCTAssertEqual(shownCount, 0)
	}

	// MARK: - 6. Top Safe Area Offset (Real Layout Frame Position)

	func testTopOffsetLayoutPositionForDefaultZeroCustomAndLegacyRestore() {
		let safeAreaMinY = testWindow.safeAreaLayoutGuide.layoutFrame.minY

		let defaultShown = expectation(description: "default shown")
		ProgressHUD.presentBanner(
			"Default offset",
			delay: 0,
			onShown: { defaultShown.fulfill() }
		)
		wait(for: [defaultShown], timeout: 1.5)

		testWindow.layoutIfNeeded()
		guard let defaultBanner = ProgressHUD.shared.viewBanner else {
			return XCTFail("Expected default banner")
		}
		XCTAssertEqual(
			defaultBanner.convert(defaultBanner.bounds, to: testWindow).minY,
			safeAreaMinY + 8,
			accuracy: 0.5
		)

		let zeroShown = expectation(description: "zero offset shown")
		ProgressHUD.presentBanner(
			"Zero offset",
			delay: 0,
			topOffset: 0,
			onShown: { zeroShown.fulfill() }
		)
		wait(for: [zeroShown], timeout: 1.5)

		testWindow.layoutIfNeeded()
		guard let zeroBanner = ProgressHUD.shared.viewBanner else {
			return XCTFail("Expected zero-offset banner")
		}
		XCTAssertEqual(
			zeroBanner.convert(zeroBanner.bounds, to: testWindow).minY,
			safeAreaMinY,
			accuracy: 0.5
		)

		let customShown = expectation(description: "custom offset shown")
		ProgressHUD.presentBanner(
			"Custom offset",
			delay: 0,
			topOffset: 56,
			onShown: { customShown.fulfill() }
		)
		wait(for: [customShown], timeout: 1.5)

		testWindow.layoutIfNeeded()
		guard let customBanner = ProgressHUD.shared.viewBanner else {
			return XCTFail("Expected custom-offset banner")
		}
		XCTAssertEqual(
			customBanner.convert(customBanner.bounds, to: testWindow).minY,
			safeAreaMinY + 56,
			accuracy: 0.5
		)

		// Subsequent standard banner restores default 8pt offset.
		ProgressHUD.bannerInfo("Back to default", delay: 0)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))
		testWindow.layoutIfNeeded()
		guard let restoredBanner = ProgressHUD.shared.viewBanner else {
			return XCTFail("Expected restored banner")
		}
		XCTAssertEqual(
			restoredBanner.convert(restoredBanner.bounds, to: testWindow).minY,
			safeAreaMinY + 8,
			accuracy: 0.5
		)
	}

	// MARK: - 7. Accessibility

	func testAccessibilityForButtonlessClickableBanner() {
		let shownExp = expectation(description: "shown")
		ProgressHUD.presentBanner(
			"Tap to view details",
			title: "Notice",
			showCloseButton: false,
			delay: 0,
			onTap: {},
			onShown: { shownExp.fulfill() }
		)
		wait(for: [shownExp], timeout: 1.5)

		guard let banner = ProgressHUD.shared.viewBanner else {
			return XCTFail("Expected banner view")
		}
		XCTAssertTrue(banner.isAccessibilityElement)
		XCTAssertEqual(banner.accessibilityLabel, "Notice, Tap to view details")
		XCTAssertEqual(banner.accessibilityTraits, .button)
	}

	func testAccessibilityForButtonlessNonClickableBanner() {
		let shownExp = expectation(description: "shown")
		ProgressHUD.presentBanner(
			"Just informational",
			title: nil,
			showCloseButton: false,
			delay: 0,
			onTap: nil,
			onShown: { shownExp.fulfill() }
		)
		wait(for: [shownExp], timeout: 1.5)

		guard let banner = ProgressHUD.shared.viewBanner else {
			return XCTFail("Expected banner view")
		}
		XCTAssertTrue(banner.isAccessibilityElement)
		XCTAssertEqual(banner.accessibilityLabel, "Just informational")
		XCTAssertEqual(banner.accessibilityTraits, .staticText)
	}

	func testAccessibilityForEmptyButtonlessAndClickableBannersAvoidsUnnamedButton() {
		let shownNonClickable = expectation(description: "empty non-clickable shown")
		ProgressHUD.presentBanner(
			nil,
			title: nil,
			showCloseButton: false,
			delay: 0,
			onTap: nil,
			onShown: { shownNonClickable.fulfill() }
		)
		wait(for: [shownNonClickable], timeout: 1.5)

		guard let nonClickableBanner = ProgressHUD.shared.viewBanner else {
			return XCTFail("Expected banner view")
		}
		XCTAssertFalse(nonClickableBanner.isAccessibilityElement)
		XCTAssertNil(nonClickableBanner.accessibilityLabel)
		XCTAssertEqual(nonClickableBanner.accessibilityTraits, .none)

		let shownClickable = expectation(description: "empty clickable shown")
		ProgressHUD.presentBanner(
			nil,
			title: nil,
			showCloseButton: false,
			delay: 0,
			onTap: {},
			onShown: { shownClickable.fulfill() }
		)
		wait(for: [shownClickable], timeout: 1.5)

		guard let clickableBanner = ProgressHUD.shared.viewBanner else {
			return XCTFail("Expected clickable banner view")
		}
		XCTAssertFalse(clickableBanner.isAccessibilityElement)
		XCTAssertNil(clickableBanner.accessibilityLabel)
		XCTAssertEqual(clickableBanner.accessibilityTraits, .none)
	}

	func testAccessibilityForButtonBearingBannerWithAndWithoutOnTap() {
		// Button-bearing banner WITH onTap: container is non-accessibility element,
		// text stack is accessible button, close button has "Close" label.
		let shownWithTap = expectation(description: "action+close+tap banner shown")
		ProgressHUD.presentBanner(
			"Body copy",
			title: "Header",
			actionTitle: "Retry",
			showCloseButton: true,
			delay: 0,
			onAction: {},
			onTap: {},
			onShown: { shownWithTap.fulfill() }
		)
		wait(for: [shownWithTap], timeout: 1.5)

		XCTAssertEqual(ProgressHUD.shared.viewBanner?.isAccessibilityElement, false)
		XCTAssertEqual(ProgressHUD.shared.bannerCloseButton?.accessibilityLabel, "Close")

		guard let textStackWithTap = ProgressHUD.shared.labelBannerTitle?.superview else {
			return XCTFail("Expected vertical text stack")
		}
		XCTAssertTrue(textStackWithTap.isAccessibilityElement)
		XCTAssertEqual(textStackWithTap.accessibilityLabel, "Header, Body copy")
		XCTAssertEqual(textStackWithTap.accessibilityTraits, .button)

		// Button-bearing banner WITHOUT onTap: both container and text stack let
		// VoiceOver navigate labels and buttons individually.
		let shownWithoutTap = expectation(description: "close-only banner shown")
		ProgressHUD.presentBanner(
			"Body copy",
			title: "Header",
			showCloseButton: true,
			delay: 0,
			onTap: nil,
			onShown: { shownWithoutTap.fulfill() }
		)
		wait(for: [shownWithoutTap], timeout: 1.5)

		XCTAssertEqual(ProgressHUD.shared.viewBanner?.isAccessibilityElement, false)
		guard let textStackWithoutTap = ProgressHUD.shared.labelBannerTitle?.superview else {
			return XCTFail("Expected vertical text stack")
		}
		XCTAssertFalse(textStackWithoutTap.isAccessibilityElement)
	}
}

private final class StubTouch: UITouch {
	private let stubView: UIView?

	init(stubView: UIView?) {
		self.stubView = stubView
		super.init()
	}

	override var view: UIView? {
		stubView
	}
}
