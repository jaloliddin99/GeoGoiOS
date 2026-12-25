import Foundation
import SwiftUI
import Lottie

/// The pin in the middle of the map: the point under its tip is where the passenger will be picked up.
struct MarkerView: View {
    @ObservedObject var viewModel: MainViewModel

    var body: some View {
        GeometryReader { screen in
            let safe = screen.safeAreaInsets
            let height = screen.size.height + safe.top + safe.bottom
            // While an address is being chosen the map is moved up by the panel, and the pin with it.
            let covered = viewModel.status == 1 ? viewModel.panelHeight + safe.bottom : 0
            MapPin(
                minutes: viewModel.serviceNotAvailable ? nil : viewModel.pickupMinutes,
                address: viewModel.serviceNotAvailable ? nil : viewModel.locationHolder.first?.addressName,
                isMoving: viewModel.markerOffset != 0,
                isNaming: viewModel.isNamingPickup,
                isOff: viewModel.serviceNotAvailable
            )
            .frame(height: 0, alignment: .bottom)
            .position(x: screen.size.width / 2, y: (height - covered) / 2 - safe.top)
            .animation(.easeInOut(duration: 0.4), value: covered)
        }
        .allowsHitTesting(false)
    }
}

/// A round head on a thin stem. The end of the stem is the bottom of this view.
struct MapPin: View {
    var minutes: Int?
    var address: String?
    var isMoving = false
    var isNaming = false
    /// Where the service does not work.
    var isOff = false

    private var fill: Color { isOff ? Look.textDisabled : Look.brand }

    var body: some View {
        VStack(spacing: 0) {
            if let address, !isMoving, !isNaming {
                Text(address)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Look.textPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .floating(in: .capsule)
                    .frame(maxWidth: 240)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
                    .transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
            }
            head
            Capsule()
                .fill(fill)
                .frame(width: 3, height: 16)
        }
        .offset(y: isMoving ? -12 : 0)
        .background(alignment: .bottom) {
            // Where the pin will come down.
            Circle()
                .fill(Look.shadow.opacity(0.45))
                .frame(width: 6, height: 6)
                .offset(y: 3)
                .opacity(isMoving ? 1 : 0)
        }
        .animation(.spring(duration: 0.25), value: isMoving)
        .animation(.easeOut(duration: 0.2), value: isNaming)
    }

    private var head: some View {
        ZStack {
            if isNaming, !isMoving {
                ProgressView().tint(.white)
            } else if let minutes, !isMoving {
                VStack(spacing: -2) {
                    Text(String(minutes)).font(.system(size: 17, weight: .bold))
                    Text("min".localize()).font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.white)
            } else {
                Circle().fill(.white).frame(width: 10, height: 10)
            }
        }
        .frame(width: 48, height: 48)
        .background(fill, in: .circle)
        .overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
        .shadow(color: Look.shadow.opacity(0.25), radius: 6, y: 3)
    }
}

/// The pickup of an order that has a destination: the pin, standing on the map itself.
struct PickupMark: View {
    @ObservedObject var viewModel: MainViewModel

    var body: some View {
        MapPin(minutes: viewModel.pickupMinutes)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            // UIKit makes the view higher than this by the height of the status bar.
            .frame(maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea()
    }
}

struct LottieEmptyStateView: UIViewRepresentable {
    var fileName: String
    var loopMode: LottieLoopMode = .loop
    
    func makeUIView(context: UIViewRepresentableContext<LottieEmptyStateView>) -> some UIView {
        
        let view = UIView(frame: .zero)
        let lottieAnimationView = LottieAnimationView(name: fileName, bundle: Bundle.main)
        lottieAnimationView.contentMode = .scaleAspectFit
        lottieAnimationView.loopMode = loopMode
        lottieAnimationView.play()
        
        lottieAnimationView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(lottieAnimationView)
        
        NSLayoutConstraint.activate([
            lottieAnimationView.widthAnchor.constraint(equalTo: view.widthAnchor),
            lottieAnimationView.heightAnchor.constraint(equalTo: view.heightAnchor)
        ])
        
        return view
    }
    
    func updateUIView(_ uiView: UIViewType, context: UIViewRepresentableContext<LottieEmptyStateView>) {
        
    }
}
