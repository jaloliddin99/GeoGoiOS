import SwiftUI

/// Five stars to tap, or to draw a finger over.
struct StarRating: View {
    @Binding var rating: Int

    private let stars = 1...5
    private let size: CGFloat = 52

    var body: some View {
        HStack(spacing: 0) {
            ForEach(stars, id: \.self) { star in
                Image(systemName: "star.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(star <= rating ? Look.star : Look.outline)
                    .frame(width: size, height: size)
            }
        }
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { touch in
                rating = min(stars.upperBound, max(stars.lowerBound, Int(touch.location.x / size) + 1))
            }
        )
        .sensoryFeedback(.selection, trigger: rating)
        .accessibilityElement()
        .accessibilityLabel("rate_driver".localize())
        .accessibilityValue("\(rating)/\(stars.upperBound)")
        .accessibilityAdjustableAction { direction in
            rating = min(stars.upperBound, max(stars.lowerBound, rating + (direction == .increment ? 1 : -1)))
        }
    }
}
