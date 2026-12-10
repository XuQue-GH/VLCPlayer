import SwiftUI
import UIKit

/// 全屏播放时的系统外观状态：状态栏与 Home 横条。
/// 由根视图控制器统一裁决，避免 SwiftUI 宿主控制器吞掉偏好设置。
final class StatusBarCenter {
    static let shared = StatusBarCenter()

    private(set) var hidden = false
    private(set) var hideHomeIndicator = false
    var onChange: (() -> Void)?

    private init() {}

    func set(hidden: Bool, hideHomeIndicator: Bool) {
        guard hidden != self.hidden || hideHomeIndicator != self.hideHomeIndicator else { return }
        self.hidden = hidden
        self.hideHomeIndicator = hideHomeIndicator
        onChange?()
    }

    func reset() {
        set(hidden: false, hideHomeIndicator: false)
    }
}

/// 根容器：只做一件事——自己决定状态栏与 Home 横条的可见性。
/// 子控制器（SwiftUI 宿主）不参与裁决，避免两套机制互相覆盖。
final class RootStatusController: UIViewController {
    private let child: UIViewController

    init(child: UIViewController) {
        self.child = child
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(child.view)
        child.didMove(toParent: self)

        StatusBarCenter.shared.onChange = { [weak self] in
            guard let self else { return }
            self.setNeedsStatusBarAppearanceUpdate()
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }

    override var prefersStatusBarHidden: Bool { StatusBarCenter.shared.hidden }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var prefersHomeIndicatorAutoHidden: Bool { StatusBarCenter.shared.hideHomeIndicator }
    override var childForStatusBarHidden: UIViewController? { nil }
    override var childForStatusBarStyle: UIViewController? { nil }
    override var childForHomeIndicatorAutoHidden: UIViewController? { nil }
}

enum RootInstaller {
    /// 把 SwiftUI 自带的根控制器包一层，保留 App 生命周期与 onOpenURL。
    @discardableResult
    static func installIfNeeded() -> RootStatusController? {
        guard let scene = keyScene(),
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first,
              let root = window.rootViewController
        else { return nil }

        if let wrapper = root as? RootStatusController { return wrapper }

        let wrapper = RootStatusController(child: root)
        window.rootViewController = wrapper
        window.makeKeyAndVisible()
        return wrapper
    }

    static func container() -> RootStatusController? {
        installIfNeeded()
    }

    private static func keyScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }
}
