//
//  FinishOrder.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 07/08/24.
//

import SwiftUI

/// The sheet shown when a ride is over: what it cost, a rating for the driver, a comment.
struct DialogRateDriver: View {
    
    @ObservedObject var viewModel: MainViewModel
    let ride: EndedRide
    @Environment(\.dismiss) private var dismiss
    @State private var comment: String = ""
    @State private var rating: Int = 3
    @State private var bill: RideBill?
    /// The final price can come a little after the end of the ride.
    @State private var isBillLoading = true
    
    var body: some View {
        VStack(spacing: 12){
            DialogToolBar(showDialog: Binding(get: { true }, set: { if !$0 { dismiss() } }), title: "order_completed".localize())
            
            Text("total_fare".localize())
                .font(.system(size: 24, weight: .medium))
                .foregroundColor(.txt)
                .padding(.top, 12)
            
            if isBillLoading {
                ProgressView()
                    .frame(height: 48)
                    .padding(.top, 12)
            } else {
                Text(bill.map { "\(RideBill.text($0.toPay)) \(getCurrencySymbol())" } ?? "—")
                    .font(.system(size: 40, weight: .bold))
                    .padding(.top, 12)
            }
            
            if let bill, bill.bonus > 0 {
                HStack(spacing: 12){
                    
                    Text("payment_with_bonus".localize())
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.txt)
                    
                    Text("\(RideBill.text(bill.bonus)) \(getCurrencySymbol())")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.main)
                    
                }
                .padding(.top, 12)
                
            }
            
            Line()
                .padding(.horizontal, 32)
                .padding(.vertical, 12)
            
            Text("rate_driver".localize())
                .font(.system(size: 16, weight: .medium))
                .padding(.top, 12)
            
            StarRating(rating: $rating, maxRating: 5) { _ in }
            .font(.title2)
            .padding(.vertical, 12)
        
            CommentField(comment: $comment, hint: "hint_good_driver".localize())
            
            Spacer()
            Button(action: {
                viewModel.rateRide(ride.id, stars: rating, comment: comment)
                dismiss()
            }, label: {
                GGButton(title: "send")
            })
            
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .edgesIgnoringSafeArea(.bottom)
        .task {
            bill = await viewModel.rideBill(ride.id)
            isBillLoading = false
            if let bill { await viewModel.showPriceOnLockScreen(bill) }
        }
        .onDisappear {
            Task { await ActivityManager.shared.endFinishOrderActivity() }
        }
    }
}
