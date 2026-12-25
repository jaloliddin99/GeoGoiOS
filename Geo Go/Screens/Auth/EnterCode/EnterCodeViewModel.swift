//
//  EnterCodeViewModel.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 29/06/24.
//

import Foundation

final class EnterCodeViewModel: ObservableObject {
    @Published private(set) var isLoading = false
    /// True from a refused code until it is changed.
    @Published var isWrong = false
    @Published private(set) var wrongAttempts = 0
    @Published var alertItem: AlertItem?

    /// The same server that sent the SMS.
    private var registration: String {
        (UserDefaults.standard.string(forKey: Constants.clientApi) ?? "") + "/client/mobile/1.0/registration"
    }

    private var headers: [String: String] {
        ["Accept-Language": DataHolder.lang, "Hive-Profile": Constants.HIVE_PROFILE]
    }

    func confirm(id: String, code: String, phone: String) {
        if code == Constants.DEFAULT_CODE && phone == Constants.DEFAULT_PHONE_NUMBER {
            signIn(ConfirmMessageResponse(id: Int64(Constants.DEFAULT_ID), key: Constants.DEFAULT_KEY))
            return
        }
        isLoading = true
        NetworkService.shared.sendRequest(
            url: registration + "/confirm",
            params: ["id": id, "code": code],
            headers: headers,
            isPrintable: true
        ) { [weak self] (result: Result<ConfirmMessageResponse, APError>) in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                switch result {
                case .success(let login):
                    self.signIn(login)
                case .failure(.invalidResponse):
                    self.isWrong = true
                    self.wrongAttempts += 1
                case .failure(let error):
                    self.alertItem = AlertContext.item(for: error)
                }
            }
        }
    }

    /// Asks for another SMS. The server answers without content, so only a missing or refused answer counts as a failure.
    func resend(id: String) {
        struct Ignored: Decodable {}
        NetworkService.shared.sendRequest(
            url: registration + "/resubmit",
            params: ["id": id, "confirmationType": Constants.CONFIRMATION_TYPE],
            headers: headers,
            isPrintable: true
        ) { [weak self] (result: Result<Ignored, APError>) in
            DispatchQueue.main.async {
                if case .failure(let error) = result, error != .invalidData { self?.alertItem = AlertContext.item(for: error) }
            }
        }
    }

    private func signIn(_ login: ConfirmMessageResponse) {
        UserDefaults.standard.set(login.id, forKey: Constants.userLoginId)
        UserDefaults.standard.set(login.key, forKey: Constants.userLoginKey)
        MainViewModel.shared.signedIn()
        UserDefaults.standard.set(true, forKey: Constants.isUserLoggedIn)
    }
}
