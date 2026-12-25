import Foundation

enum VoipConfig {
    /// The app's own server, which vouches for the passenger. It must never get a call request itself.
    static let mainServer = "https://uz.geogo.io"

    /// The test server for calls between the passenger's and the driver's app: "CallServerURL" in the git-ignored file
    /// Secrets.plist next to the ride code, on the computer that builds the app. Debug builds only. Without it there are
    /// no calls, and the call button dials the phone as it always has.
    static let endpoints: VoipEndpoints? = {
#if DEBUG
        guard let file = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
              let address = NSDictionary(contentsOf: file)?["CallServerURL"] as? String,
              let endpoints = VoipEndpoints(address),
              URL(string: endpoints.base)?.host != URL(string: mainServer)?.host else { return nil }
        return endpoints
#else
        return nil
#endif
    }()

    static var isEnabled: Bool { endpoints != nil }
}

/// What the calls do, without tokens, addresses or names. Written in debug builds only.
func callLog(_ text: String) {
#if DEBUG
    print("VoIP: \(text)")
#endif
}

/// One random id per installation, kept across logouts and updates: the server ties a session to it. Not a secret.
enum DeviceIdentity {
    private static let key = "voipDeviceId"

    static func deviceId(in defaults: UserDefaults = .standard) -> String {
        if let saved = defaults.string(forKey: key), VoipContract.isValidDeviceId(saved) { return saved }
        let created = UUID().uuidString.lowercased()
        defaults.set(created, forKey: key)
        return created
    }
}
