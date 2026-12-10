import SwiftUI
import UIKit

/// 播放页把控件显隐同步给根控制器，由根控制器决定状态栏和 Home 横条。
final class ChromeState {
    var onChange: ((Bool) -> Void)?

    var hidden = false {
        didSet {
            guard oldValue != hidden else { return }
            onChange?(hidden)
        }
    }
}

/// 播放页宿主。作为根控制器的子控制器呈现，不再走模态，
/// 这样状态栏与 Home 横条只由根控制器一处裁决。
final class PlayerHostController: UIHostingController<PlayerScreen> {
    private let chrome: ChromeState

    init(request: PlaylistRequest, onClose: @escaping () -> Void) {
        let chromeState = ChromeState()
        chrome = chromeState
        super.init(
            rootView: PlayerScreen(
                items: request.items,
                startIndex: request.startIndex,
                chromeState: chromeState,
                onClose: onClose
            )
        )
        view.backgroundColor = .black
        chromeState.onChange = { hidden in
            StatusBarCenter.shared.set(hidden: hidden, hideHomeIndicator: hidden)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class PlayerPresenter {
    static let shared = PlayerPresenter()

    private weak var host: PlayerHostController?
    private var busy = false

    private init() {}

    func present(request: PlaylistRequest, onClose: @escaping () -> Void) {
        guard !busy, host == nil else { return }
        attemptPresent(request: request, onClose: onClose, remaining: 6)
    }

    private func attemptPresent(request: PlaylistRequest, onClose: @escaping () -> Void, remaining: Int) {
        guard let root = RootInstaller.container() else {
            guard remaining > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.attemptPresent(request: request, onClose: onClose, remaining: remaining - 1)
            }
            return
        }

        busy = true
        let controller = PlayerHostController(request: request) { [weak self] in
            self?.dismiss()
            onClose()
        }

        controller.view.frame = root.view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.alpha = 0
        root.addChild(controller)
        root.view.addSubview(controller.view)
        controller.didMove(toParent: root)
        host = controller

        UIView.animate(withDuration: 0.2) {
            controller.view.alpha = 1
        } completion: { _ in
            self.busy = false
        }
    }

    func dismiss() {
        guard let controller = host else { return }
        busy = true
        host = nil
        StatusBarCenter.shared.reset()

        UIView.animate(withDuration: 0.2) {
            controller.view.alpha = 0
        } completion: { _ in
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
            self.busy = false
        }
    }
}
