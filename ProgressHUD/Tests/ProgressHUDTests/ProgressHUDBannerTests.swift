import UIKit
import XCTest
@testable import ProgressHUD

final class ProgressHUDBannerTests: XCTestCase {

	private var testWindow: UIWindow!

	override func setUp() {
		super.setUp()
		testWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
		testWindow.isHidden = false
		ProgressHUD.window = testWindow
		cleanUpActiveBanner()
	}

	override func tearDown() {
		cleanUpActiveBanner()
		ProgressHUD.window = testWindow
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

	// MARK: - 1. BannerHandle Targeted Dismiss

	func testTargetedBannerHideDoesNotDismissNewerBanner() {
		let firstShown = expectation(description: "first shown")
		let firstDismissed = expectation(description: "first dismissed")
		let secondShown = expectation(description: "second shown")
		var secondDismissCount = 0

		let firstHandle = ProgressHUD.bannerCustom(
			"First message",
			title: "First",
			delay: 0,
			onShown: { firstShown.fulfill() },
			onDismissed: { firstDismissed.fulfill() }
		)
		wait(for: [firstShown], timeout: 1.5)

		let secondHandle = ProgressHUD.bannerCustom(
			"Second message",
			title: "Second",
			delay: 0,
			onShown: { secondShown.fulfill() },
			onDismissed: { secondDismissCount += 1 }
		)
		wait(for: [firstDismissed, secondShown], timeout: 1.5)

		XCTAssertNotEqual(firstHandle, secondHandle)
		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, secondHandle)

		// Hiding the stale first handle must NOT dismiss the newer second banner.
		ProgressHUD.bannerHide(firstHandle)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, secondHandle)
		XCTAssertNotNil(ProgressHUD.shared.viewBanner)
		XCTAssertEqual(secondDismissCount, 0)

		// Hiding the active second handle dismisses it cleanly.
		ProgressHUD.bannerHide(secondHandle)
		waitUntil(timeout: 1.5) {
			ProgressHUD.shared.viewBanner == nil
		}

		XCTAssertNil(ProgressHUD.shared.activeBannerHandle)
		XCTAssertEqual(secondDismissCount, 1)
	}

	func testStandardBannerAPIsReturnDistinctHandlesAndSupportTargetedHide() {
		let handles: [ProgressHUD.BannerHandle] = [
			ProgressHUD.banner("Title", "Message", delay: 0),
			ProgressHUD.banner(.info, "Info", delay: 0),
			ProgressHUD.banner(.warning, "Warn", actionTitle: "Retry", delay: 0, onAction: {}),
			ProgressHUD.bannerSuccess("Success", delay: 0),
			ProgressHUD.bannerError("Error", delay: 0),
			ProgressHUD.bannerWarning("Warning", delay: 0),
			ProgressHUD.bannerInfo("Info 2", delay: 0),
			ProgressHUD.bannerLoading("Loading")
		]

		XCTAssertEqual(Set(handles).count, handles.count)
		flushMainQueue()
		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, handles.last)

		// Stale handle does not hide the active loading banner.
		ProgressHUD.bannerHide(handles[0])
		flushMainQueue()
		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, handles.last)

		// Matching handle hides it.
		ProgressHUD.bannerHide(handles.last!)
		waitUntil(timeout: 1.5) {
			ProgressHUD.shared.viewBanner == nil
		}
		XCTAssertNil(ProgressHUD.shared.activeBannerHandle)
	}

	// MARK: - 2. Pre-Presentation Cancellation

	func testPrePresentationCancellationSkipsPresentationAndFiresOnDismissedOnce() {
		let existingShown = expectation(description: "existing shown")
		let existingHandle = ProgressHUD.bannerCustom(
			"Existing banner",
			delay: 0,
			onShown: { existingShown.fulfill() }
		)
		wait(for: [existingShown], timeout: 1.5)

		var shownCount = 0
		var dismissedCount = 0
		let cancelledDismissed = expectation(description: "cancelled dismissed")

		let cancelledHandle = ProgressHUD.bannerCustom(
			"Cancelled before display",
			delay: 0,
			onShown: { shownCount += 1 },
			onDismissed: {
				dismissedCount += 1
				cancelledDismissed.fulfill()
			}
		)
		// Hide synchronously before the queued main-thread presentation executes.
		ProgressHUD.bannerHide(cancelledHandle)
		// Calling twice must remain idempotent.
		ProgressHUD.bannerHide(cancelledHandle)

		wait(for: [cancelledDismissed], timeout: 1.5)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(shownCount, 0)
		XCTAssertEqual(dismissedCount, 1)
		// Existing banner on screen was not disturbed.
		XCTAssertEqual(ProgressHUD.shared.activeBannerHandle, existingHandle)
		XCTAssertNotNil(ProgressHUD.shared.viewBanner)
		XCTAssertTrue(ProgressHUD.shared.cancelledBannerHandles.isEmpty)
	}

	func testPrePresentationCancellationFromBackgroundThread() {
		var shownCount = 0
		var dismissedCount = 0
		let dismissedExp = expectation(description: "background cancelled dismissed")

		let handle = ProgressHUD.bannerCustom(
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
			ProgressHUD.bannerHide(handle)
			syncCancelDone.signal()
		}
		syncCancelDone.wait()

		wait(for: [dismissedExp], timeout: 1.5)
		flushMainQueue()
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(shownCount, 0)
		XCTAssertEqual(dismissedCount, 1)
		XCTAssertNil(ProgressHUD.shared.viewBanner)
		XCTAssertTrue(ProgressHUD.shared.cancelledBannerHandles.isEmpty)
	}

	func testMissingWindowFiresOnDismissedOnceWithoutOnShown() {
		ProgressHUD.shared.main = nil
		var shownCount = 0
		var dismissedCount = 0

		let handle = ProgressHUD.BannerHandle()
		ProgressHUD.shared.showCustomBanner(
			handle: handle,
			title: "No Window",
			message: "Fallback",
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
			onDismissed: { dismissedCount += 1 }
		)

		XCTAssertEqual(shownCount, 0)
		XCTAssertEqual(dismissedCount, 1)
		XCTAssertNil(ProgressHUD.shared.viewBanner)
	}

	// MARK: - 3. Body Tap vs Action Button

	func testBodyTapFiresOnTapAndDismissesWithoutDoubleFiring() {
		let shownExp = expectation(description: "shown")
		let dismissedExp = expectation(description: "dismissed")
		var tapCount = 0
		var actionCount = 0

		ProgressHUD.bannerCustom(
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

		ProgressHUD.bannerCustom(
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

	func testGestureDelegateExcludesUIControlTouches() {
		let shownExp = expectation(description: "shown")
		ProgressHUD.bannerCustom(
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

		let actionTouch = StubTouch(stubView: actionButton)
		let closeTouch = StubTouch(stubView: closeButton)
		let bodyTouch = StubTouch(stubView: ProgressHUD.shared.viewBanner)

		XCTAssertFalse(ProgressHUD.shared.gestureRecognizer(tapGesture, shouldReceive: actionTouch))
		XCTAssertFalse(ProgressHUD.shared.gestureRecognizer(tapGesture, shouldReceive: closeTouch))
		XCTAssertTrue(ProgressHUD.shared.gestureRecognizer(tapGesture, shouldReceive: bodyTouch))
	}

	func testBodyTapWithoutOnTapPreservesDismissBehavior() {
		let shownExp = expectation(description: "shown")
		let dismissedExp = expectation(description: "dismissed")

		ProgressHUD.bannerCustom(
			"Dismiss on tap",
			delay: 0,
			onShown: { shownExp.fulfill() },
			onDismissed: { dismissedExp.fulfill() }
		)
		wait(for: [shownExp], timeout: 1.5)

		ProgressHUD.shared.handleBannerBodyTap()
		wait(for: [dismissedExp], timeout: 1.5)

		XCTAssertNil(ProgressHUD.shared.viewBanner)
	}

	// MARK: - 4. onShown & onDismissed Lifecycle Guarantees

	func testOnShownFiresImmediatelyBeforeOnTapWhenTappedDuringFadeIn() {
		var events: [String] = []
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
			onShown: { events.append("onShown") },
			onDismissed: {
				events.append("onDismissed")
				dismissedExp.fulfill()
			}
		)

		// Tap synchronously while entrance animation is still in progress.
		ProgressHUD.shared.handleBannerBodyTap()
		wait(for: [dismissedExp], timeout: 1.5)
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

		XCTAssertEqual(events.filter { $0 == "onShown" }.count, 1)
		XCTAssertEqual(events.filter { $0 == "onTap" }.count, 1)
		XCTAssertEqual(events.filter { $0 == "onDismissed" }.count, 1)
		XCTAssertEqual(events.first, "onShown")
		XCTAssertLessThan(events.firstIndex(of: "onShown")!, events.firstIndex(of: "onTap")!)
	}

	func testOnShownFiresImmediatelyBeforeOnActionWhenTappedDuringFadeIn() {
		var events: [String] = []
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
			onShown: { events.append("onShown") },
			onDismissed: {
				events.append("onDismissed")
				dismissedExp.fulfill()
			}
		)

		ProgressHUD.shared.handleBannerActionTap()
		wait(for: [dismissedExp], timeout: 1.5)
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))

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

		// Replace immediately before A finishes fading in.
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

		let handleA = ProgressHUD.bannerCustom(
			"Banner A",
			delay: 0,
			onShown: { firstShown.fulfill() },
			onDismissed: { firstDismissedCount += 1 }
		)
		wait(for: [firstShown], timeout: 1.5)

		// Begin hiding A, then immediately replace with B while A's hide animation is still running.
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

	// MARK: - 5. Top Safe Area Offset

	func testTopOffsetDefaultsTo8AndAppliesCustomValue() {
		let defaultShown = expectation(description: "default shown")
		ProgressHUD.bannerCustom(
			"Default offset",
			delay: 0,
			onShown: { defaultShown.fulfill() }
		)
		wait(for: [defaultShown], timeout: 1.5)

		XCTAssertEqual(ProgressHUD.shared.bannerTopConstraint?.constant, 8)

		let customShown = expectation(description: "custom shown")
		ProgressHUD.bannerCustom(
			"Custom offset",
			delay: 0,
			topOffset: 56,
			onShown: { customShown.fulfill() }
		)
		wait(for: [customShown], timeout: 1.5)

		XCTAssertEqual(ProgressHUD.shared.bannerTopConstraint?.constant, 56)

		// Subsequent standard banner restores default 8pt offset.
		ProgressHUD.bannerInfo("Back to default", delay: 0)
		flushMainQueue()
		XCTAssertEqual(ProgressHUD.shared.bannerTopConstraint?.constant, 8)
	}

	// MARK: - 6. Accessibility

	func testAccessibilityForButtonlessClickableBanner() {
		let shownExp = expectation(description: "shown")
		ProgressHUD.bannerCustom(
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
		ProgressHUD.bannerCustom(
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

	func testAccessibilityForButtonBearingBanner() {
		let shownActionExp = expectation(description: "action banner shown")
		ProgressHUD.bannerCustom(
			"Message with action",
			title: "Title",
			actionTitle: "Retry",
			showCloseButton: false,
			delay: 0,
			onAction: {},
			onTap: {},
			onShown: { shownActionExp.fulfill() }
		)
		wait(for: [shownActionExp], timeout: 1.5)

		XCTAssertEqual(ProgressHUD.shared.viewBanner?.isAccessibilityElement, false)

		let shownCloseExp = expectation(description: "close banner shown")
		ProgressHUD.bannerCustom(
			"Message with close",
			title: "Title",
			showCloseButton: true,
			delay: 0,
			onTap: {},
			onShown: { shownCloseExp.fulfill() }
		)
		wait(for: [shownCloseExp], timeout: 1.5)

		XCTAssertEqual(ProgressHUD.shared.viewBanner?.isAccessibilityElement, false)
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
