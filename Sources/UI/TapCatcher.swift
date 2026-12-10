import SwiftUI
import UIKit

/// 用 UIKit 手势识别器接管单击/双击。
/// SwiftUI 的 SpatialTapGesture 在 iOS 16 上存在不触发的情况，
/// UIKit 的 UITapGestureRecognizer 行为稳定，且能与 SwiftUI 的拖动手势共存。
struct TapCatcher: UIViewRepresentable {
    var onSingleTap: () -> Void
    var onDoubleTap: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap, onDoubleTap: onDoubleTap)
    }

    func makeUIView(context: Context) -> UIView {
        let view = TouchPassThroughView()
        view.backgroundColor = .clear

        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDouble(_:)))
        double.numberOfTapsRequired = 2
        double.cancelsTouchesInView = false
        double.delegate = context.coordinator

        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingle(_:)))
        single.numberOfTapsRequired = 1
        single.cancelsTouchesInView = false
        single.delegate = context.coordinator
        single.require(toFail: double)

        view.addGestureRecognizer(single)
        view.addGestureRecognizer(double)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onDoubleTap = onDoubleTap
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onSingleTap: () -> Void
        var onDoubleTap: (CGPoint) -> Void

        init(onSingleTap: @escaping () -> Void, onDoubleTap: @escaping (CGPoint) -> Void) {
            self.onSingleTap = onSingleTap
            self.onDoubleTap = onDoubleTap
        }

        @objc func handleSingle(_ recognizer: UITapGestureRecognizer) {
            onSingleTap()
        }

        @objc func handleDouble(_ recognizer: UITapGestureRecognizer) {
            onDoubleTap(recognizer.location(in: recognizer.view))
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

/// 只让手势识别器工作，不吞掉其它触摸。
final class TouchPassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? self : hit
    }
}
