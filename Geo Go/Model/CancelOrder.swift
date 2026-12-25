//
//  CancelOrder.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 04/08/24.
//

import Foundation

struct FeedBackPostModel: Encodable {
    let complainent: String
    let message: String
    let orderId: Int64
    let type: String
}
