import SwiftUI

/// While a car is being looked for: rings around the pickup, and below them how long it takes already.
struct SearchDriver: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var start = Date()

    /// When the bar is full. The search goes on after that.
    private static let usualTime: TimeInterval = 4 * 60

    var body: some View {
        ZStack(alignment: .bottom) {
            SearchPulse()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            panel
        }
    }

    private var panel: some View {
        VStack(spacing: 16) {
            TimelineView(.periodic(from: start, by: 1)) { now in
                let time = max(0, now.date.timeIntervalSince(start))
                VStack(spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        SheetTitle("car_search".localize())
                        Spacer()
                        Text(String(format: "%02d:%02d", Int(time) / 60, Int(time) % 60))
                            .font(.system(size: 15, weight: .medium).monospacedDigit())
                            .foregroundStyle(Look.textSecondary)
                    }
                    Capsule()
                        .fill(Look.surfaceRaised)
                        .overlay {
                            Capsule()
                                .fill(Look.brand)
                                .scaleEffect(x: min(1, time / Self.usualTime), anchor: .leading)
                                .animation(.linear(duration: 1), value: time)
                        }
                        .clipShape(.capsule)
                        .frame(height: 4)
                }
            }
            OrderedRoute(places: viewModel.routeNames)
            SoftButton(title: "cancel_order".localize(), kind: .danger, isLoading: viewModel.isLoading) {
                viewModel.showCancelOrderAlert = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .mapPanel(height: $viewModel.panelHeight)
    }
}

/// Three rings that grow out of a point one after another.
private struct SearchPulse: View {
    private let seconds = 3.0
    private let reach: CGFloat = 96

    var body: some View {
        TimelineView(.animation) { now in
            let time = now.date.timeIntervalSinceReferenceDate / seconds
            ZStack {
                ForEach(0..<3, id: \.self) { ring in
                    let grown = (time + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .fill(Look.brand.opacity(0.28 * (1 - grown)))
                        .frame(width: 2 * reach * grown, height: 2 * reach * grown)
                }
                Circle().fill(.white).frame(width: 20, height: 20).shadow(color: Look.shadow.opacity(0.25), radius: 4, y: 1)
                Circle().fill(Look.brand).frame(width: 14, height: 14)
            }
            .frame(width: 2 * reach, height: 2 * reach)
        }
        .accessibilityHidden(true)
    }
}
