import SwiftUI

extension Color {
    // Fixed in both themes: white has to stay readable on them.
    static let callRed = Color(hex: "E53935")
    static let callGreen = Color(hex: "119D57")
    static let callWaiting = Color(hex: "2B2A28")
}

struct CallActions {
    /// Ends the call, or declines the one that is ringing here.
    var hangUp: () -> Void = {}
    var answer: () -> Void = {}
    var toggleMute: () -> Void = {}
    var toggleSpeaker: () -> Void = {}
    /// Back to the map with the call still up.
    var minimize: () -> Void = {}
    var callAgain: () -> Void = {}
    var callByPhone: () -> Void = {}
    var allowMicrophone: () -> Void = {}
    var close: () -> Void = {}
}

/// The whole call screen, drawn from `state` alone so every phase can be previewed without a call.
///
/// One large status line, and three large round controls.
struct CallScreen: View {
    let state: CallUiState
    let actions: CallActions

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            CallIdentity(state: state)
            Spacer(minLength: 0)
            CallControls(state: state, actions: actions)
                .frame(maxWidth: 420)
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
    }

    private var topBar: some View {
        ZStack {
            Text("call_in_app".localize())
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 64)

            if state.phase.isLive {
                HStack {
                    Button(action: actions.minimize) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.primary)
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("call_back_to_map".localize())
                    Spacer()
                }
                .padding(.leading, 8)
            }
        }
        .frame(height: 56)
    }
}

// MARK: - Who is being called and where the call stands

private struct CallIdentity: View {
    let state: CallUiState
    @State private var isSlow = false

    var body: some View {
        VStack(spacing: 0) {
            CallAvatar(phase: state.phase, photo: state.driver.photo)

            Text(title)
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(.primary)
                .multilineTextAlignment(.center)
                .padding(.top, 20)
                .padding(.horizontal, 24)

            if state.phase != .microphoneNeeded, let car = state.driver.car {
                Text(car)
                    .font(.system(size: 15))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                    .padding(.horizontal, 24)
            }

            status
                .padding(.top, 24)
                .padding(.bottom, 12)
        }
    }

    private var title: String {
        if state.phase == .microphoneNeeded { return "call_mic_title".localize() }
        return callPartyName(state)
    }

    @ViewBuilder
    private var status: some View {
        if case .connected(let since) = state.phase {
            CallTimer(since: since)
                .font(.system(size: 44, weight: .medium))
                .foregroundColor(.primary)
        } else {
            let text = callStatusText(state, isSlow: isSlow)
            VStack(spacing: 8) {
                if let headline = text.headline {
                    Text(headline)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(.primary)
                }
                if let detail = text.detail {
                    Text(detail)
                        .font(.system(size: 16))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: 360)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 32)
            .task(id: state.phase) {
                isSlow = false
                guard state.phase == .connecting else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                isSlow = !Task.isCancelled
            }
        }
    }
}

/// Counts from the moment both sides can hear each other.
private struct CallTimer: View {
    let since: TimeInterval

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Text(formatCallDuration(Int(ProcessInfo.processInfo.systemUptime - since)))
                .monospacedDigit()
        }
    }
}

private func callPartyName(_ state: CallUiState) -> String {
    let name = state.driver.name ?? ""
    return name.isEmpty ? "call_driver".localize() : name
}

/// Headline and, where the passenger can do something about it, one line of what to do.
/// `isSlow`: connecting takes longer, as just after an order was accepted, so it says why.
private func callStatusText(_ state: CallUiState, isSlow: Bool = false) -> (headline: String?, detail: String?) {
    let failed = "call_failed".localize()
    switch state.phase {
    case .idle, .connecting:
        return ("call_connecting".localize(), isSlow ? "call_connecting_slow".localize() : nil)
    case .ringing:
        return ("call_ringing".localize(), nil)
    case .incoming:
        return ("call_incoming".localize(), nil)
    case .connected:
        return (nil, nil)
    case .microphoneNeeded:
        // The title already says what is wrong; this is only the why.
        return (nil, "call_mic_text".localize())
    case .ended(let outcome, let duration):
        switch outcome {
        case .finished: return ("call_ended".localize(), duration.map(formatCallDuration))
        case .noAnswer: return ("call_no_answer".localize(), nil)
        case .busy: return ("call_busy".localize(), nil)
        case .notAllowed: return (failed, "call_error_not_allowed".localize())
        case .network: return (failed, "call_error_network".localize())
        case .previousCall: return (failed, "call_error_previous".localize())
        case .unreachable: return (failed, "call_error_unreachable".localize())
        case .tryLater: return (failed, "call_error_try_later".localize())
        case .usePhone: return (failed, nil)
        }
    }
}

private struct CallAvatar: View {
    let phase: CallPhase
    let photo: Image?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let diameter: CGFloat = 112

    private var isWaiting: Bool { phase == .connecting || phase == .ringing || phase == .incoming }

    private var isConnected: Bool {
        if case .connected = phase { return true }
        return false
    }

    /// After a failure the picture gives way to a sign of what went wrong.
    private var showsPhoto: Bool {
        switch phase {
        case .microphoneNeeded: return false
        case .ended(let outcome, _): return outcome == .finished
        default: return true
        }
    }

    private var symbol: String {
        switch phase {
        case .microphoneNeeded: return "mic.slash.fill"
        case .ended(.noAnswer, _): return "phone.arrow.up.right"
        case .ended(.network, _): return "wifi.slash"
        case .ended(let outcome, _) where outcome != .finished: return "phone.down.fill"
        default: return "person.fill"
        }
    }

    var body: some View {
        ZStack {
            if isWaiting && !reduceMotion { rings }
            Circle()
                .fill(Color.main.opacity(0.18))
                .frame(width: Self.diameter, height: Self.diameter)
            if let photo, showsPhoto {
                photo
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.diameter, height: Self.diameter)
                    .clipShape(Circle())
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 46))
                    .foregroundColor(.main)
            }
            if isConnected {
                Circle()
                    .strokeBorder(Color.callGreen, lineWidth: 3)
                    .frame(width: Self.diameter, height: Self.diameter)
            }
        }
        .frame(width: Self.diameter + 64, height: Self.diameter + 64)
        .accessibilityHidden(true)
    }

    /// Two rings leaving the avatar: the only motion on the screen, and only while waiting.
    private var rings: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate / 1.8
            ZStack {
                ForEach([0.0, 0.5], id: \.self) { offset in
                    let progress = (time + offset).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(Color.main.opacity(0.45 * (1 - progress)), lineWidth: 2)
                        .frame(width: Self.diameter + 64 * progress, height: Self.diameter + 64 * progress)
                }
            }
        }
    }
}

// MARK: - Controls

private struct CallControls: View {
    let state: CallUiState
    let actions: CallActions

    var body: some View {
        switch state.phase {
        case .incoming:
            // Far apart, so that neither is hit for the other.
            HStack(alignment: .top, spacing: 0) {
                callButton("phone.down.fill", "call_decline".localize(), .callRed, action: actions.hangUp)
                callButton("phone.fill", "call_answer".localize(), .callGreen, action: actions.answer)
            }
        case .connecting, .ringing, .connected:
            liveControls
        case .microphoneNeeded:
            choices(primary: "call_mic_allow".localize(), primaryAction: actions.allowMicrophone, offerPhone: true)
        case .ended(.notAllowed, _):
            // The server said no to this call: asking again changes nothing, the phone still works.
            if state.canCallByPhone {
                choices(primary: "call_by_phone".localize(), primaryAction: actions.callByPhone, offerPhone: false)
            } else {
                closeButton
            }
        case .idle, .ended(.finished, _):
            // A finished call closes by itself; the space is kept so nothing jumps on the way out.
            Color.clear.frame(height: 104)
        case .ended where !state.isSettled:
            closeButton
        case .ended:
            choices(primary: "call_again".localize(), primaryAction: actions.callAgain, offerPhone: true)
        }
    }

    private var liveControls: some View {
        HStack(alignment: .top, spacing: 0) {
            // "On" for this control is the unusual state: the microphone is off.
            toggle(state.muted ? "mic.slash.fill" : "mic.fill", "call_microphone".localize(),
                   isOn: state.muted, action: actions.toggleMute)

            callButton("phone.down.fill", "call_hang_up".localize(), .callRed, action: actions.hangUp)

            toggle("speaker.wave.2.fill", "call_speaker".localize(),
                   isOn: state.speaker, action: actions.toggleSpeaker)
        }
    }

    private func callButton(_ symbol: String, _ label: String, _ color: Color,
                            action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 30))
                    .foregroundColor(.white)
                    .frame(width: 76, height: 76)
                    .background(color, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            controlLabel(label)
        }
        .frame(maxWidth: .infinity)
    }

    private func toggle(_ symbol: String, _ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 24))
                    .foregroundColor(isOn ? Color(.systemBackground) : .primary)
                    .frame(width: 64, height: 64)
                    .background(Color.primary.opacity(isOn ? 1 : 0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            controlLabel(label)
        }
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
    }

    private func controlLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundColor(.secondary)
            .lineLimit(1)
            .accessibilityHidden(true)
    }

    private func choices(primary: String, primaryAction: @escaping () -> Void, offerPhone: Bool) -> some View {
        VStack(spacing: 0) {
            Button(action: primaryAction) {
                Text(primary)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.main, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)

            if offerPhone && state.canCallByPhone {
                Button(action: actions.callByPhone) {
                    Text("call_by_phone".localize())
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.28), lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }

            closeButton
                .padding(.top, 4)
        }
    }

    private var closeButton: some View {
        Button(action: actions.close) {
            Text("call_close".localize())
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.secondary)
                .frame(minWidth: 120, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The bar over the map

struct ActiveCallBar: View {
    let state: CallUiState
    let onOpen: () -> Void
    let onHangUp: () -> Void

    private var isConnected: Bool {
        if case .connected = state.phase { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 17))
                    Text(callPartyName(state))
                        .font(.system(size: 15, weight: .semibold))
                    status
                        .font(.system(size: 15))
                        .opacity(0.85)
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("call_return".localize())

            Button(action: onHangUp) {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 15))
                    .foregroundColor(.callRed)
                    .frame(width: 34, height: 34)
                    .background(Color.white, in: Circle())
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((state.phase == .incoming ? "call_decline" : "call_hang_up").localize())
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .background(isConnected ? Color.callGreen : Color.callWaiting, ignoresSafeAreaEdges: .top)
    }

    @ViewBuilder
    private var status: some View {
        if case .connected(let since) = state.phase {
            CallTimer(since: since)
        } else {
            Text(callStatusText(state).headline ?? "")
        }
    }
}
