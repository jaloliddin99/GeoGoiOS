//
//  AddNameScreen.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 22/06/24.
//

import SwiftUI

struct AddNameScreen: View {
    @State private var username = ""
    @State private var showPhone = false
    @FocusState private var isFocused: Bool

    private var name: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        AuthPage(step: 0) {
            AuthHeading(title: "what_is_your_name".localize())
            AuthFieldFrame(icon: "person.fill", isFocused: isFocused) {
                TextField("", text: $username, prompt: Text("enter_your_name".localize()).foregroundStyle(Look.textDisabled))
                    .font(.system(size: 17))
                    .foregroundStyle(Look.textPrimary)
                    .tint(Look.brand)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($isFocused)
                    .onSubmit { showPhone = !name.isEmpty }
            }
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
            .padding(.top, 24)
        } bottom: {
            PrimaryButton(title: "continue".localize()) { showPhone = true }
                .disabled(name.isEmpty)
        }
        .onAppear { isFocused = true }
        .navigationDestination(isPresented: $showPhone) { EnterPhoneScreen(username: name) }
    }
}

#Preview {
    NavigationStack { AddNameScreen() }
}
