import SwiftUI
import UIKit

/// 播放页把控件显隐状态交给宿主控制器。
final class ChromeState {
    var onChange: ((Bool) -> Void)?

    var hidden = false {
        didSet {
            guard oldValue != hidden else { return }
            onChange?(hidden)
        }
    }
}

/// 采用系统播放器（AVPlayerViewController 全屏）同一套做法：
/// 全屏模态呈现，由被呈现的控制器直接回答状态栏与 Home 横条偏好，
/// 并把子控制器的裁决权收回自己（childFor* 返回 nil）。
final class PlayerHostController: UIHostingController<PlayerScreen> {
    private let chrome: ChromeState

    init(request: PlaylistRequest, onClose: @escaping () -> Void) {
        let state = ChromeState()
        chrome = state
        super.init(
            rootView: PlayerScreen(
                items: request.items,
                startIndex: request.startIndex,
                chromeState: state,
                onClose: onClose
            )
        )

        modalPresentationStyle = .fullScreen
        modalPresentationCapturesStatusBarAppearance = true
        view.backgroundColor = .black

        state.onChange = { [weak self] hidden in
            guard let self else { return }
            self.setNeedsStatusBarAppearanceUpdate()
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
            self.presentingViewController?.setNeedsStatusBarAppearanceUpdate()
            self.presentingViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var prefersStatusBarHidden: Bool { chrome.hidden }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var prefersHomeIndicatorAutoHidden: Bool { chrome.hidden }

    override var childForStatusBarHidden: UIViewController? { nil }
    override var childForStatusBarStyle: UIViewController? { nil }
    override var childForHomeIndicatorAutoHidden: UIViewController? { nil }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
}

final class PlayerPresenter {
    static let shared = PlayerPresenter()

    private weak var host: PlayerHostController?
    private var busy = false

    private init() {}

    func present(request: PlaylistRequest, onClose: @escaping () -> Void) {
        guard !busy, host == nil else { return }
        attemptPresent(request: request, onClose: onClose, remaining: 8)
    }

    private func attemptPresent(request: PlaylistRequest, onClose: @escaping () -> Void, remaining: Int) {
        guard let root = Self.topController() else {
            guard remaining > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.attemptPresent(request: request, onClose: onClose, remaining: remaining - 1)
            }
            return
        }

        busy = true
        let controller = PlayerHostController(request: request) { [weak self] in
            self?.dismiss { onClose() }
        }
        host = controller
        root.present(controller, animated: true) { [weak self] in
            self?.busy = false
        }
    }

    func dismiss(completion: (() -> Void)? = nil) {
        guard let controller = host else {
            completion?()
            return
        }
        busy = true
        host = nil
        controller.dismiss(animated: true) { [weak self] in
            self?.busy = false
            completion?()
        }
    }

    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first,
              var top = window.rootViewController else { return nil }

        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top is UIAlertController ? nil : top
    }
}
