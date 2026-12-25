import Combine
import UIKit

/// Lets the passenger feel the turns a call takes; it only follows `CallController`. iOS plays this while
/// the app is in front; on the lock screen the system gives its own signs.
@MainActor
final class CallHaptics {
    private var watching: AnyCancellable?
    private var phase = CallPhase.idle

    init(controller: CallController) {
        // @Published delivers before the change is stored, so the new state is taken from here.
        watching = controller.$state.map(\.phase).removeDuplicates().sink { [weak self] in self?.follow($0) }
    }

    private func follow(_ next: CallPhase) {
        let cue = CallCue.between(phase, next)
        phase = next
        switch cue {
        case .pickedUp: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case .ended: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .notReached: UINotificationFeedbackGenerator().notificationOccurred(.error)
        case nil: break
        }
    }
}
