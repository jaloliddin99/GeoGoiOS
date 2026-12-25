import Foundation

/// Whether a call owns the app's audio session. While it does, nothing else may change the category
/// or deactivate the session: that would cut the microphone.
enum CallAudio {
    @MainActor static private(set) var isInUse = false

    /// Only for the sound of a call (`WebRtcCallMedia`).
    @MainActor static func take() { isInUse = true }
    @MainActor static func release() { isInUse = false }
}
