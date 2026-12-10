import SwiftUI
import UIKit

/// 播放页把控件显隐同步给 UIKit 宿主，由宿主控制状态栏和 Home 横条。
final class ChromeState: ObservableObject {
    var onChange: ((Bool) -> Void)?

    @Published var hidden = false {
        didSet {
            guard oldValue != hidden else { return }
            onChange?(hidden)
        }
    }
}

/// 播放页必须由自定义 UIHostingController 全屏呈现。
/// SwiftUI 的 fullScreenCover 里 statusBarHidden 偶尔不会跟随状态刷新，
/// UIKit 宿主直接实现 prefersStatusBarHidden 更可靠、可逆。
final class PlayerHostController: UIHostingController<PlayerScreen> {
    private let chrome: ChromeState

    init(request: PlaylistRequest, onClose: @escaping () -> Void) {
        let chromeState = ChromeState()
        self.chrome = chromeState
        super.init(
            rootView: PlayerScreen(
                items: request.items,
                startIndex: request.startIndex,
                chromeState: chromeState,
                onClose: onClose
            )
        )
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
        view.backgroundColor = .black

        chromeState.onChange = { [weak self] _ in
            guard let self else { return }
            self.setNeedsStatusBarAppearanceUpdate()
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var prefersStatusBarHidden: Bool { chrome.hidden }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { chrome.hidden }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
}

final class PlayerPresenter {
    static let shared = PlayerPresenter()

    private weak var presented: PlayerHostController?
    private var busy = false

    private init() {}

    func present(request: PlaylistRequest, onClose: @escaping () -> Void) {
        guard !busy, presented == nil else { return }
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
            let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first,
            let root = window.rootViewController
        else { return }

        let top = topmost(from: root)
        guard !(top is UIAlertController) else { return }

        busy = true
        let host = PlayerHostController(request: request, onClose: { [weak self] in
            self?.dismiss()
            onClose()
        })
        presented = host
        top.present(host, animated: true) { [weak self] in
            self?.busy = false
        }
    }

    func dismiss() {
        guard let presented else { return }
        busy = true
        presented.dismiss(animated: true) { [weak self] in
            self?.presented = nil
            self?.busy = false
        }
    }

    private func topmost(from controller: UIViewController) -> UIViewController {
        var top = controller
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }
}
