//
//  DialogBottomCancelOrder.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 04/08/24.
//

import SwiftUI

/// Asks why an order was cancelled. It is cancelled already, so the question can be skipped.
struct DialogBottomCancelOrder: View {
    @ObservedObject var mainVm: MainViewModel
    let ride: EndedRide
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: String?

    /// In the app rather than from a server, so that the list is there whenever it is needed.
    private static let reasons = [
        "cancel_reason_driver_far",
        "cancel_reason_long_wait",
        "cancel_reason_driver_asked",
        "cancel_reason_plans_changed",
        "cancel_reason_wrong_address",
        "cancel_reason_other",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12){
            DialogToolBar(showDialog: Binding(get: { true }, set: { if !$0 { dismiss() } }), title: "cancel_order".localize())
            Text("cancel_order_reason".localize())
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.txt)
            
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Self.reasons, id: \.self) { reason in
                        HStack(alignment: .center) {
                            RadioButton(isSelected: chosen == reason)
                            Text(reason.localize())
                                .foregroundColor(.txt)
                                .lineLimit(2)
                                .padding(.leading, 12)
                            Spacer()
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            chosen = reason
                        }
                    }
                }
            }
            
            // Until a reason is chosen there is nothing to send, and the button only closes the sheet.
            Button(action: {
                if let chosen { mainVm.sendCancelReason(ride.id, reason: chosen.localize()) }
                dismiss()
            }) {
                GGButton(title: chosen == nil ? "skip" : "send")
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }
}
