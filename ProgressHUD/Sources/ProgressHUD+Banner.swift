//
// Copyright (c) 2025 Related Code - https://relatedcode.com
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.

import UIKit

private final class BannerCancellationRegistry: @unchecked Sendable {
	static let shared = BannerCancellationRegistry()

	private let lock = NSLock()
	private var cancelledHandles = Set<ProgressHUD.BannerHandle>()

	func markCancelled(_ handle: ProgressHUD.BannerHandle) {
		lock.lock()
		cancelledHandles.insert(handle)
		lock.unlock()
	}

	func consumeCancelled(_ handle: ProgressHUD.BannerHandle) -> Bool {
		lock.lock()
		let removed = cancelledHandles.remove(handle) != nil
		lock.unlock()
		return removed
	}

	func remove(_ handle: ProgressHUD.BannerHandle) {
		lock.lock()
		cancelledHandles.remove(handle)
		lock.unlock()
	}

	var isEmpty: Bool {
		lock.lock()
		let empty = cancelledHandles.isEmpty
		lock.unlock()
		return empty
	}
}

// MARK: - Show Banner
extension ProgressHUD {

	nonisolated static func markBannerHandleCancelled(_ handle: BannerHandle) {
		BannerCancellationRegistry.shared.markCancelled(handle)
	}

	nonisolated static func consumeCancelledBannerHandle(_ handle: BannerHandle) -> Bool {
		BannerCancellationRegistry.shared.consumeCancelled(handle)
	}

	nonisolated static func removeCancelledBannerHandle(_ handle: BannerHandle) {
		BannerCancellationRegistry.shared.remove(handle)
	}

	nonisolated static var hasPendingCancelledBannerHandles: Bool {
		!BannerCancellationRegistry.shared.isEmpty
	}

	func showBanner(handle: BannerHandle, title: String?, message: String?, delay: TimeInterval) {
		if Self.consumeCancelledBannerHandle(handle) { return }
		setupWindow()
		guard main != nil else { return }
		removeBanner()
		if Self.consumeCancelledBannerHandle(handle) { return }

		activeBannerHandle = handle
		textBannerTitle = title ?? ""
		textBannerMessage = message ?? ""
		bannerType = nil
		bannerIcon = nil
		bannerIconTintColor = nil
		bannerActionTitle = nil
		bannerActionTintColor = nil
		bannerActionHandler = nil
		bannerTapHandler = nil
		bannerShownHandler = nil
		bannerDismissedHandler = nil
		bannerTopOffset = nil
		bannerDidNotifyShown = false
		isHidingBanner = false
		bannerDismissible = true
		bannerShowCloseButton = true
		bannerInteraction = true

		setupBannerView()
		animateBannerIn(for: handle)
		scheduleBannerDismiss(delay: delay)
		createBannerObserver()
	}

	func showBanner(
		handle: BannerHandle,
		type: BannerType,
		title: String?,
		message: String?,
		delay: TimeInterval?,
		actionTitle: String? = nil,
		actionTintColor: UIColor? = nil,
		showCloseButton: Bool = true,
		onAction: (() -> Void)? = nil
	) {
		if Self.consumeCancelledBannerHandle(handle) { return }
		setupWindow()
		guard main != nil else { return }
		removeBanner()
		if Self.consumeCancelledBannerHandle(handle) { return }

		activeBannerHandle = handle
		textBannerTitle = title ?? ""
		textBannerMessage = message ?? ""
		bannerType = type
		bannerIcon = nil
		bannerIconTintColor = nil
		bannerActionTitle = actionTitle
		bannerActionTintColor = actionTintColor
		bannerActionHandler = onAction
		bannerTapHandler = nil
		bannerShownHandler = nil
		bannerDismissedHandler = nil
		bannerTopOffset = nil
		bannerDidNotifyShown = false
		isHidingBanner = false

		// loading 类型不可关闭且阻塞交互
		if type == .loading {
			bannerDismissible = false
			bannerShowCloseButton = false
			bannerInteraction = false
		} else {
			bannerDismissible = true
			bannerShowCloseButton = showCloseButton
			bannerInteraction = true
		}

		setupBannerView()
		animateBannerIn(for: handle)

		// 如果指定了 delay 或者不是 loading 类型，自动隐藏
		if let delay = delay, delay > 0 {
			scheduleBannerDismiss(delay: delay)
		} else if type != .loading {
			// 非 loading 类型默认 3 秒后自动隐藏
			scheduleBannerDismiss(delay: 3.0)
		}

		createBannerObserver()
	}

	func showCustomBanner(
		handle: BannerHandle,
		title: String?,
		message: String?,
		icon: UIImage?,
		iconTintColor: UIColor?,
		actionTitle: String?,
		actionTintColor: UIColor?,
		showCloseButton: Bool,
		delay: TimeInterval,
		topOffset: CGFloat?,
		onAction: (() -> Void)?,
		onTap: (() -> Void)?,
		onShown: (() -> Void)?,
		onDismissed: (() -> Void)?
	) {
		if Self.consumeCancelledBannerHandle(handle) {
			onDismissed?()
			return
		}
		setupWindow()
		guard main != nil else {
			onDismissed?()
			return
		}
		removeBanner()
		if Self.consumeCancelledBannerHandle(handle) {
			onDismissed?()
			return
		}

		activeBannerHandle = handle
		textBannerTitle = title ?? ""
		textBannerMessage = message ?? ""
		bannerType = nil
		bannerIcon = icon
		bannerIconTintColor = iconTintColor
		bannerActionTitle = actionTitle
		bannerActionTintColor = actionTintColor
		bannerActionHandler = onAction
		bannerTapHandler = onTap
		bannerShownHandler = onShown
		bannerDismissedHandler = onDismissed
		bannerTopOffset = topOffset
		bannerDidNotifyShown = false
		isHidingBanner = false
		bannerDismissible = true
		bannerShowCloseButton = showCloseButton
		bannerInteraction = true

		setupBannerView()
		animateBannerIn(for: handle)

		if delay > 0 {
			scheduleBannerDismiss(delay: delay)
		}

		createBannerObserver()
	}

	private func setupBannerView() {
		// 创建主容器（使用 UIVisualEffectView）
		let effectView = createGlassEffectView()
		viewBanner = effectView

		// 创建水平 stack view
		let horizontalStack = UIStackView()
		horizontalStack.axis = .horizontal
		horizontalStack.spacing = 8
		horizontalStack.alignment = .center
		horizontalStack.translatesAutoresizingMaskIntoConstraints = false

		// 添加图标
		if let type = bannerType {
			let iconView = createIconView(for: type)
			bannerIconView = iconView
			horizontalStack.addArrangedSubview(iconView)
		} else if let customIcon = bannerIcon {
			let iconView = createCustomIconView(image: customIcon)
			bannerIconView = iconView
			horizontalStack.addArrangedSubview(iconView)
		}

		// 创建垂直 stack view（包含 title 和 message）
		let verticalStack = UIStackView()
		verticalStack.axis = .vertical
		verticalStack.spacing = 4
		verticalStack.alignment = .leading

		// 添加 title label
		if !textBannerTitle.isEmpty {
			let titleLabel = UILabel()
			titleLabel.text = textBannerTitle
			titleLabel.font = fontBannerTitle
			titleLabel.textColor = colorBannerTitle
			titleLabel.numberOfLines = 1
			labelBannerTitle = titleLabel
			verticalStack.addArrangedSubview(titleLabel)
		}

		// 添加 message label
		if !textBannerMessage.isEmpty {
			let messageLabel = UILabel()
			messageLabel.text = textBannerMessage
			messageLabel.font = fontBannerMessage
			messageLabel.textColor = colorBannerMessage
			messageLabel.numberOfLines = 4
			labelBannerMessage = messageLabel
			verticalStack.addArrangedSubview(messageLabel)
		}

		horizontalStack.addArrangedSubview(verticalStack)

		// 添加可选操作按钮
		if let actionTitle = bannerActionTitle, !actionTitle.isEmpty {
			let actionButton = createActionButton(title: actionTitle)
			bannerActionButton = actionButton
			horizontalStack.addArrangedSubview(actionButton)
		}

		// 添加关闭按钮
		if bannerDismissible && bannerShowCloseButton {
			let closeButton = createCloseButton()
			bannerCloseButton = closeButton
			horizontalStack.addArrangedSubview(closeButton)
		}

		// 将 stack view 添加到 effect view 的 contentView
		effectView.contentView.addSubview(horizontalStack)

		// 设置约束
		NSLayoutConstraint.activate([
			horizontalStack.topAnchor.constraint(equalTo: effectView.contentView.topAnchor, constant: 12),
			horizontalStack.bottomAnchor.constraint(equalTo: effectView.contentView.bottomAnchor, constant: -12),
			horizontalStack.leadingAnchor.constraint(equalTo: effectView.contentView.leadingAnchor, constant: 16),
			horizontalStack.trailingAnchor.constraint(equalTo: effectView.contentView.trailingAnchor, constant: -16)
		])

		// 设置 banner 的位置和大小
		effectView.translatesAutoresizingMaskIntoConstraints = false
		main.addSubview(effectView)

		NSLayoutConstraint.activate([
			effectView.topAnchor.constraint(equalTo: main.safeAreaLayoutGuide.topAnchor, constant: bannerTopOffset ?? 8),
			effectView.leadingAnchor.constraint(equalTo: main.leadingAnchor, constant: 16),
			effectView.trailingAnchor.constraint(equalTo: main.trailingAnchor, constant: -16)
		])

		// 添加点击手势
		if bannerDismissible {
			let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleBannerBodyTap))
			tapGesture.delegate = self
			effectView.addGestureRecognizer(tapGesture)
		}

		// 配置无障碍属性
		let accessibilityParts = [textBannerTitle, textBannerMessage].filter { !$0.isEmpty }
		let accessibilityText = accessibilityParts.isEmpty ? nil : accessibilityParts.joined(separator: ", ")

		if bannerActionButton == nil && bannerCloseButton == nil {
			let shouldExposeBanner = !accessibilityParts.isEmpty
			effectView.isAccessibilityElement = shouldExposeBanner
			effectView.accessibilityLabel = shouldExposeBanner ? accessibilityText : nil
			effectView.accessibilityTraits = shouldExposeBanner ? (bannerTapHandler != nil ? .button : .staticText) : .none
			verticalStack.isAccessibilityElement = false
			verticalStack.accessibilityLabel = nil
			verticalStack.accessibilityTraits = .none
		} else {
			effectView.isAccessibilityElement = false
			effectView.accessibilityLabel = nil
			effectView.accessibilityTraits = .none

			let shouldExposeTextButton = bannerTapHandler != nil && !accessibilityParts.isEmpty
			verticalStack.isAccessibilityElement = shouldExposeTextButton
			verticalStack.accessibilityLabel = shouldExposeTextButton ? accessibilityText : nil
			verticalStack.accessibilityTraits = shouldExposeTextButton ? .button : .none
		}

		// 如果不允许交互，添加透明遮罩层
		if !bannerInteraction {
			let blockingView = UIView(frame: main.bounds)
			blockingView.backgroundColor = UIColor.black.withAlphaComponent(0.001)
			blockingView.tag = 9999 // 标记用于后续移除
			main.insertSubview(blockingView, belowSubview: effectView)
		}

		// 强制布局以获取实际位置与高度，然后设置圆角
		main.layoutIfNeeded()
		let cornerRadius = min(32, effectView.bounds.height / 2)
		effectView.layer.cornerRadius = cornerRadius
	}

	private func createGlassEffectView() -> UIVisualEffectView {
		let effectView: UIVisualEffectView

		if #available(iOS 26.0, *) {
			let glassEffect = UIGlassEffect(style: .regular)
			glassEffect.tintColor = UIColor.white.withAlphaComponent(0.1)
			effectView = UIVisualEffectView(effect: glassEffect)
		} else {
			let blurEffect = UIBlurEffect(style: .systemUltraThinMaterial)
			effectView = UIVisualEffectView(effect: blurEffect)
		}

		// 圆角会在布局完成后动态设置
		effectView.clipsToBounds = true

		// iOS 26 以下版本添加边框
		if #available(iOS 26.0, *) {
			// iOS 26+ glassEffect 自带边框效果，不需要额外添加
		} else {
			effectView.layer.borderWidth = 1
			effectView.layer.borderColor = UIColor.label.withAlphaComponent(0.1).cgColor
		}

		return effectView
	}

	private func createIconView(for type: BannerType) -> UIView {
		switch type {
		case .loading:
			let indicator = UIActivityIndicatorView(style: .medium)
			indicator.color = colorBannerTitle
			indicator.startAnimating()
			indicator.translatesAutoresizingMaskIntoConstraints = false
			NSLayoutConstraint.activate([
				indicator.widthAnchor.constraint(equalToConstant: 24),
				indicator.heightAnchor.constraint(equalToConstant: 24)
			])
			return indicator

		case .success:
			return createIconImageView(systemName: "checkmark.circle")

		case .error:
			return createIconImageView(systemName: "xmark.circle")

		case .warning:
			return createIconImageView(systemName: "exclamationmark.bubble")

		case .info:
			return createIconImageView(systemName: "info.circle")
		}
	}

	private func createIconImageView(systemName: String) -> UIImageView {
		let imageView = UIImageView()
		let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
		imageView.image = UIImage(systemName: systemName, withConfiguration: config)
		imageView.tintColor = colorBannerTitle
		imageView.contentMode = .scaleAspectFit
		imageView.translatesAutoresizingMaskIntoConstraints = false

		NSLayoutConstraint.activate([
			imageView.widthAnchor.constraint(equalToConstant: 24),
			imageView.heightAnchor.constraint(equalToConstant: 24)
		])

		return imageView
	}

	private func createCustomIconView(image: UIImage) -> UIImageView {
		let resolvedImage = bannerIconTintColor != nil
			? image.withRenderingMode(.alwaysTemplate)
			: image
		let imageView = UIImageView(image: resolvedImage)
		imageView.tintColor = bannerIconTintColor ?? colorBannerTitle
		imageView.contentMode = .scaleAspectFit
		imageView.translatesAutoresizingMaskIntoConstraints = false

		NSLayoutConstraint.activate([
			imageView.widthAnchor.constraint(equalToConstant: 24),
			imageView.heightAnchor.constraint(equalToConstant: 24)
		])

		return imageView
	}

	private func createActionButton(title: String) -> UIButton {
		let button = UIButton(type: .system)
		button.setTitle(title, for: .normal)
		button.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
		button.setTitleColor(bannerActionTintColor ?? .systemBlue, for: .normal)
		button.addTarget(self, action: #selector(handleBannerActionTap), for: .touchUpInside)
		button.setContentHuggingPriority(.required, for: .horizontal)
		button.setContentCompressionResistancePriority(.required, for: .horizontal)
		button.translatesAutoresizingMaskIntoConstraints = false
		return button
	}

	private func isBannerVisible(_ banner: UIView) -> Bool {
		guard let window = banner.window,
			  !window.isHidden,
			  window.alpha > 0.01,
			  !banner.isHidden,
			  banner.alpha > 0.01 else {
			return false
		}
		let frameInWindow = banner.convert(banner.bounds, to: window)
		return !frameInWindow.intersection(window.bounds).isEmpty
	}

	private func notifyBannerShownIfNeeded() {
		guard !bannerDidNotifyShown else { return }
		bannerDidNotifyShown = true
		let handler = bannerShownHandler
		bannerShownHandler = nil
		handler?()
	}

	private func clearBannerInteractionHandlers() {
		bannerActionHandler = nil
		bannerTapHandler = nil
		bannerShownHandler = nil
	}

	@objc func handleBannerBodyTap() {
		guard !isHidingBanner else { return }
		guard let handler = bannerTapHandler else {
			hideBanner()
			return
		}
		let shownHandler: (() -> Void)?
		if !bannerDidNotifyShown, let banner = viewBanner, isBannerVisible(banner) {
			bannerDidNotifyShown = true
			shownHandler = bannerShownHandler
		} else {
			shownHandler = nil
		}
		clearBannerInteractionHandlers()
		hideBanner()
		shownHandler?()
		handler()
	}

	@objc func handleBannerActionTap() {
		guard !isHidingBanner else { return }
		guard let handler = bannerActionHandler else {
			hideBanner()
			return
		}
		let shownHandler: (() -> Void)?
		if !bannerDidNotifyShown, let banner = viewBanner, isBannerVisible(banner) {
			bannerDidNotifyShown = true
			shownHandler = bannerShownHandler
		} else {
			shownHandler = nil
		}
		clearBannerInteractionHandlers()
		hideBanner()
		shownHandler?()
		handler()
	}

	private func createCloseButton() -> UIButton {
		let button = UIButton(type: .system)
		let config = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
		button.setImage(UIImage(systemName: "xmark", withConfiguration: config), for: .normal)
		button.tintColor = colorBannerTitle.withAlphaComponent(0.6)
		button.accessibilityLabel = "Close"
		button.addTarget(self, action: #selector(hideBanner), for: .touchUpInside)
		button.translatesAutoresizingMaskIntoConstraints = false

		NSLayoutConstraint.activate([
			button.widthAnchor.constraint(equalToConstant: 24),
			button.heightAnchor.constraint(equalToConstant: 24)
		])

		return button
	}

	private func animateBannerIn(for handle: BannerHandle) {
		guard let banner = viewBanner else { return }

		// 初始位置在顶部外面
		banner.transform = CGAffineTransform(translationX: 0, y: -20)
		banner.alpha = 0

		UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseInOut, .allowUserInteraction], animations: {
			banner.transform = .identity
			banner.alpha = 1
		}, completion: { [weak self] finished in
			guard let self = self else { return }
			guard finished,
				  !self.isHidingBanner,
				  self.viewBanner === banner,
				  self.activeBannerHandle == handle,
				  self.isBannerVisible(banner) else {
				return
			}
			self.notifyBannerShownIfNeeded()
		})
	}

	private func scheduleBannerDismiss(delay: TimeInterval) {
		timerBanner?.invalidate()
		timerBanner = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
			guard let self = self else { return }
			self.hideBanner()
		}
	}
}

// MARK: - Hide Banner
extension ProgressHUD {

	func hideBannerIfMatching(_ handle: BannerHandle) {
		Self.removeCancelledBannerHandle(handle)
		guard activeBannerHandle == handle else { return }
		hideBanner()
	}

	@objc func hideBanner() {
		timerBanner?.invalidate()
		timerBanner = nil

		guard let banner = viewBanner, !isHidingBanner else { return }
		isHidingBanner = true
		clearBannerInteractionHandlers()
		removeBannerObserver()

		let bannerToHide = banner
		UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseInOut, animations: {
			bannerToHide.transform = CGAffineTransform(translationX: 0, y: -20)
			bannerToHide.alpha = 0
		}, completion: { [weak self] _ in
			guard let self = self else { return }
			if self.viewBanner === bannerToHide {
				self.removeBanner()
			}
		})
	}
}

// MARK: - Remove Banner
extension ProgressHUD {

	private func removeBanner() {
		timerBanner?.invalidate()
		timerBanner = nil
		removeBannerObserver()

		let dismissedHandler = bannerDismissedHandler

		// 移除阻塞层
		main?.subviews.first(where: { $0.tag == 9999 })?.removeFromSuperview()

		labelBannerMessage?.removeFromSuperview()
		labelBannerTitle?.removeFromSuperview()
		bannerIconView?.removeFromSuperview()
		bannerActionButton?.removeFromSuperview()
		bannerCloseButton?.removeFromSuperview()
		viewBanner?.removeFromSuperview()

		activeBannerHandle = nil
		labelBannerMessage = nil
		labelBannerTitle = nil
		bannerIconView = nil
		bannerActionButton = nil
		bannerCloseButton = nil
		viewBanner = nil
		bannerType = nil
		bannerIcon = nil
		bannerIconTintColor = nil
		bannerActionTitle = nil
		bannerActionTintColor = nil
		bannerActionHandler = nil
		bannerTapHandler = nil
		bannerShownHandler = nil
		bannerDismissedHandler = nil
		bannerTopOffset = nil
		bannerDidNotifyShown = false
		isHidingBanner = false
		bannerDismissible = true
		bannerShowCloseButton = true
		bannerInteraction = true

		dismissedHandler?()
	}
}

// MARK: - Orientation Observer
extension ProgressHUD {

	private func removeBannerObserver() {
		if let observer = observerBanner {
			NotificationCenter.default.removeObserver(observer)
			observerBanner = nil
		}
	}

	private func createBannerObserver() {
		observerBanner = NotificationCenter.default.addObserver(forName: orientationDidChange, object: nil, queue: .main) { notification in
			// Banner 使用 Auto Layout，会自动适配旋转
			// 不需要额外处理
		}
	}
}

// MARK: - UIGestureRecognizerDelegate
extension ProgressHUD: UIGestureRecognizerDelegate {

	public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		var current = touch.view
		while let view = current {
			if view is UIControl {
				return false
			}
			current = view.superview
		}
		return true
	}
}
