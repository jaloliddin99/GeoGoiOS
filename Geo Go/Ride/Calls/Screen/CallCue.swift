/// What a call lets the hand feel, for somebody who is not looking at the screen.
enum CallCue: Equatable {
    /// Accepted here, or the two can hear each other now.
    case pickedUp
    /// Over, whoever hung up.
    case ended
    /// Nobody answered, or the call did not come about.
    case notReached

    /// Nil when the step from `before` to `after` is nothing to feel.
    static func between(_ before: CallPhase, _ after: CallPhase) -> CallCue? {
        guard before.isLive else { return nil }
        switch (before, after) {
        case (.incoming, .connecting):
            return .pickedUp
        case (.connected, .connected):
            return nil
        case (_, .connected):
            return .pickedUp
        case (_, .ended(.finished, _)):
            return .ended
        // The phone's dialler takes over at once.
        case (_, .ended(.usePhone, _)):
            return nil
        case (_, .ended):
            return .notReached
        default:
            return nil
        }
    }
}
