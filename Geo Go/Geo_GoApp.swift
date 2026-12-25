//
//  Geo_GoApp.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 21/06/24.
//

import SwiftUI
import Firebase


@main
struct Geo_GoApp: App {
    
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(Constants.isUserLoggedIn) var isUserLoggedIn: Bool = false
    
    var body: some Scene {
        WindowGroup {
            if isUserLoggedIn {
                HomeScreen()
                    .safeAreaInset(edge: .top, spacing: 0) { ActiveCallBarHost() }
                    .onAppear {
                        requestNotificationPermissions()
                        updateLanguage()
                    }
            } else {
                AccessScreen()
                    .onAppear {
                        updateLanguage()
                    }
                    .onOpenURL { Signup.open($0) }
            }
        }
    }
    
    func requestNotificationPermissions() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error = error {
                print("Error requesting notification permissions: \(error)")
            } else {
                print("Notification permissions granted: \(granted)")
            }
        }
    }
}
