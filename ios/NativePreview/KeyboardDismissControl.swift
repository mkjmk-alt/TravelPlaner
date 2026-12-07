import SwiftUI
import UIKit

@MainActor
func dismissEditingKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

struct KeyboardDismissControl: UIViewRepresentable {
    func makeUIView(context: Context) -> AnchorView { AnchorView() }
    func updateUIView(_ uiView: AnchorView, context: Context) {}

    final class AnchorView: UIView {
        private let button = UIButton(type: .system)
        private weak var hostWindow: UIWindow?
        private var buttonBottom: NSLayoutConstraint?
        private var buttonTrailing: NSLayoutConstraint?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false

            var configuration = UIButton.Configuration.filled()
            configuration.title = "키보드 내리기"
            configuration.image = UIImage(systemName: "keyboard.chevron.compact.down")
            configuration.imagePadding = 6
            configuration.cornerStyle = .capsule
            configuration.baseBackgroundColor = UIColor(TripPlotTheme.slate)
            configuration.baseForegroundColor = .white
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
            button.configuration = configuration
            button.accessibilityIdentifier = "dismissKeyboard"
            button.translatesAutoresizingMaskIntoConstraints = false
            button.isHidden = true
            button.addTarget(self, action: #selector(dismissKeyboard), for: .touchUpInside)

            let notifications = NotificationCenter.default
            notifications.addObserver(self, selector: #selector(keyboardFrameChanged(_:)),
                                      name: UIResponder.keyboardWillShowNotification, object: nil)
            notifications.addObserver(self, selector: #selector(keyboardFrameChanged(_:)),
                                      name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
            notifications.addObserver(self, selector: #selector(keyboardWillHide),
                                      name: UIResponder.keyboardWillHideNotification, object: nil)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard hostWindow !== window else { return }
            button.removeFromSuperview()
            button.isHidden = true
            buttonBottom = nil
            buttonTrailing = nil
            hostWindow = window
            guard let window else { return }

            // Attach to the scene window so the same control works over presented sheets and alerts.
            window.addSubview(button)
            let bottom = button.bottomAnchor.constraint(equalTo: window.topAnchor)
            let trailing = button.trailingAnchor.constraint(equalTo: window.trailingAnchor, constant: -10)
            trailing.priority = .defaultHigh
            buttonBottom = bottom
            buttonTrailing = trailing
            NSLayoutConstraint.activate([
                trailing,
                bottom,
                button.trailingAnchor.constraint(lessThanOrEqualTo: window.safeAreaLayoutGuide.trailingAnchor, constant: -10),
                button.leadingAnchor.constraint(greaterThanOrEqualTo: window.safeAreaLayoutGuide.leadingAnchor, constant: 10),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            ])
        }

        @objc private func keyboardFrameChanged(_ notification: Notification) {
            guard let window = hostWindow, window.isKeyWindow,
                  let screen = window.windowScene?.screen,
                  let endFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            if let keyboardScreen = notification.object as? UIScreen, keyboardScreen !== screen { return }
            let frame = window.convert(endFrame, from: screen.coordinateSpace)
            let intersection = window.bounds.intersection(frame)
            guard !intersection.isNull, intersection.height > 1 else {
                button.isHidden = true
                return
            }

            buttonBottom?.constant = max(intersection.minY - 6, window.safeAreaInsets.top + 44) - window.bounds.minY
            buttonTrailing?.constant = intersection.maxX - window.bounds.maxX - 10
            window.bringSubviewToFront(button)
            button.isHidden = false
        }

        @objc private func keyboardWillHide() {
            button.isHidden = true
        }

        @objc private func dismissKeyboard() {
            hostWindow?.endEditing(true)
        }
    }
}
