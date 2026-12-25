import Combine
import SwiftUI
import UIKit

/// Shows the call screen above everything the app shows, sheets included.
@MainActor
final class CallWindow {
    private let controller: CallController
    private var window: UIWindow?
    private var visibility: AnyCancellable?

    init(controller: CallController) {
        self.controller = controller
        visibility = controller.$isScreenVisible.removeDuplicates().sink { [weak self] isVisible in
            if isVisible { self?.show() } else { self?.hide() }
        }
    }

    private func show() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard window == nil,
              let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        else { return }
        // A keyboard would stay in front of the call.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)

        let window = UIWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.rootViewController = UIHostingController(rootView: CallRoot(controller: controller))
        window.accessibilityViewIsModal = true
        // Shown without becoming the key window: code that looks for that one expects the app's.
        window.isHidden = false
        window.alpha = 0
        UIView.animate(withDuration: 0.2) { window.alpha = 1 }
        self.window = window
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func hide() {
        guard let window else { return }
        self.window = nil
        UIApplication.shared.isIdleTimerDisabled = false
        window.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.2, animations: { window.alpha = 0 }, completion: { _ in window.isHidden = true })
    }
}

struct CallRoot: View {
    @ObservedObject var controller: CallController

    var body: some View {
        CallScreen(state: controller.state, actions: CallActions(
            hangUp: controller.hangUp,
            answer: controller.answer,
            toggleMute: controller.toggleMute,
            toggleSpeaker: controller.toggleSpeaker,
            minimize: controller.minimize,
            callAgain: controller.callAgain,
            callByPhone: controller.callByPhone,
            allowMicrophone: controller.allowMicrophone,
            close: controller.close
        ))
        .task(id: controller.state.phase) {
            switch controller.state.phase {
            case .ended(.finished, _):
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if !Task.isCancelled { controller.close() }
            case .ended(.usePhone, _) where controller.state.canCallByPhone:
                // Calls in the app are not for this passenger: say nothing, just dial.
                controller.callByPhone()
            default:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            controller.startIfMicrophoneAllowed()
        }
    }
}

/// The call, folded down to one line at the top while the passenger is back on the map.
struct ActiveCallBarHost: View {
    var body: some View {
        if let controller = InAppCalls.controller { ActiveCallBarWatcher(controller: controller) }
    }
}

private struct ActiveCallBarWatcher: View {
    @ObservedObject var controller: CallController

    var body: some View {
        if controller.state.phase.isLive && !controller.isScreenVisible {
            ActiveCallBar(state: controller.state, onOpen: controller.reopen, onHangUp: controller.hangUp)
        }
    }
}
