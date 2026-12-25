# Calls between the passenger and the driver (test)

The call button in the chat calls the driver's app over the internet instead of dialling their phone, and the driver can
call the passenger. It follows the Android passenger app (`data/voip`, `debug/Pilot*`) and backend guide R6. The SIP and
sound code in `Geo Go/Ride/Calls/Sip` is the one of the UzDriver iOS app.

## Off unless switched on

- **Release builds** never have it: `VoipConfig` returns no server there, and the button dials the phone as before.
- **Debug builds** have it only with an address in `Geo Go/Ride/Secrets.plist`. Git ignores that file; do not put the
  address anywhere else:

  ```xml
  <plist version="1.0"><dict>
      <key>CallServerURL</key><string>https://...</string>
  </dict></plist>
  ```

  The app's own server (`uz.geogo.io`) is refused as an address there: the guide forbids it.

## How it signs in

While an order has a driver (states 2 to 4), `PilotSignIn` keeps the app signed in to the test server. The app's own
server vouches for the passenger with a one-time ticket; the ordinary login never goes to the test server. The driver's
app has to sign in for the same order too. Tokens, passes and the SIP password stay in memory and are never logged.

## What is missing

- **The driver's call reaches only an open app.** Waking a closed or locked phone needs Apple's call pushes: a VoIP
  certificate, `PushKit` and `CallKit`. The server also has to know them for this app.
- **Before a release:** the background mode `audio` is in `Geo-Go-Info.plist` for every build, because iOS has no other
  place for it. Apple may ask what it is for as long as calls are off.
- The WebRTC package adds to the size of every build, also with calls off.

## Tests

`bash Tests/run.sh` on a Mac also runs the calls' tests: SIP, sign-in, session and call flow, and the call screen's rules.
The sound itself can only be tried on two phones.
