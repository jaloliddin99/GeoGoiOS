import AudioToolbox
import Combine
import UIKit
import UserNotifications

/// Makes the phone ring while the driver's call waits for the passenger: a notification with the system ringtone and
/// "answer" and "decline" buttons, and vibration. It only follows `CallController`; it decides nothing about the call.
@MainActor
final class IncomingCallAlert {
    nonisolated static let category = "voip.incoming"
    private static let answerAction = "voip.answer"
    private static let declineAction = "voip.decline"
    private static let requestId = "voip.incoming.call"

    private let controller: CallController
    private var watching: AnyCancellable?
    private var vibration: Task<Void, Never>?
    private var answerWhenActive: AnyCancellable?

    init(controller: CallController) {
        self.controller = controller
        // @Published delivers before the change is stored, so the new state is taken from here.
        watching = controller.$state.map { $0.phase == .incoming }.removeDuplicates().sink { [weak self] isRinging in
            if isRinging { self?.begin() } else { self?.end() }
        }
    }

    private func begin() {
        let center = UNUserNotificationCenter.current()
        // Set here and not once: the button texts follow the language of the app.
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            actions: [
                // In front, because iOS gives no microphone to an app that is not.
                UNNotificationAction(identifier: Self.answerAction, title: "call_answer".localize(), options: [.foreground]),
                UNNotificationAction(identifier: Self.declineAction, title: "call_decline".localize(), options: [.destructive])
            ],
            intentIdentifiers: []
        )])
        let content = UNMutableNotificationContent()
        content.title = "call_driver".localize()
        content.body = "call_incoming".localize()
        content.sound = .defaultRingtone
        content.categoryIdentifier = Self.category
        center.add(UNNotificationRequest(identifier: Self.requestId, content: content, trigger: nil))

        vibration = Task { @MainActor in
            while !Task.isCancelled {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func end() {
        guard vibration != nil else { return }
        vibration?.cancel()
        vibration = nil
        answerWhenActive = nil
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.requestId])
        center.removeDeliveredNotifications(withIdentifiers: [Self.requestId])
    }

    /// One of the notification's buttons, or a tap on it.
    func act(on action: String) {
        // By now the call may have been accepted on the screen, or be over.
        guard controller.state.phase == .incoming else { return }
        switch action {
        case Self.declineAction: controller.hangUp()
        case Self.answerAction: answerOnceActive()
        default: controller.reopen()
        }
    }

    /// The button brings the app to the front, and the microphone is there only once it has arrived.
    private func answerOnceActive() {
        if UIApplication.shared.applicationState == .active { return controller.answer() }
        answerWhenActive = NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .first()
            .sink { [weak self] _ in self?.controller.answer() }
    }
}
