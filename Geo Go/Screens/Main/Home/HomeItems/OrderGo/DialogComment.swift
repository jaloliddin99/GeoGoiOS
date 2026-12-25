import SwiftUI

/// A word to the driver, typed or picked from the usual ones.
struct DialogComment: View {
    @ObservedObject var viewModel: MainViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var comment = ""

    private static let usual = ["comment_call_first", "comment_change", "comment_empty_boot", "comment_seat_belts"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTitle("comment".localize())
                .padding(.top, 8)
            SheetField(hint: "enter_comment".localize(), text: $comment)
            if comment.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Self.usual, id: \.self) { text in
                        Button { comment = text.localize() } label: {
                            Text(text.localize())
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Look.textPrimary)
                                .padding(.horizontal, 14)
                                .frame(height: 44)
                                .background(Look.surfaceRaised, in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(PressedStyle())
                    }
                }
            }
            PrimaryButton(title: "save".localize()) {
                viewModel.comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
                dismiss()
            }
            .disabled(comment.isEmpty && viewModel.comment.isEmpty)
            .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .fittedSheet()
        .onAppear { comment = viewModel.comment }
    }
}
