# GeoGo iOS compared with GeoGo Android

Date: 2026-12-25. iOS: `main` at 7ce3642 (2025-05-26), plus the newer chat work on the Mac that is not on GitHub yet.
Android: `master` at 9bf3d980 (2026-12-24), which is the reference for behaviour.

**How far this was checked:** by reading both code bases and asking the public servers whether they answer. The iOS app
was not built or run for this. "Done" and "missing" describe the code, not a test on a phone.

## State of the work (evening of 2026-12-25)

All ten steps are written. Steps 1 to 9 are on the branch `android-parity`, one commit each; step 10 is one commit on top
of it, on the branch `android-parity-calls`, so that the rest can go to GitHub while the repository is public. The Mac's
chat work (`mac-work`) is merged in. The text below this section is the comparison from before the work and is kept as it
was.

**Checked:** debug and release builds on the Mac, unsigned, and tests of the logic (`bash Tests/run.sh`). **Not checked:
nothing has run on a phone yet**, and no order has been followed with this version.

| # | State | Still open |
| --- | --- | --- |
| 1 | Built | Somebody who is logged in already keeps the old server addresses until they log in again |
| 2 | Built | |
| 3 | Built | Regions without a tracking server stay on the old, unencrypted socket |
| 4 | Built | |
| 5 | Built | |
| 6 | Built | |
| 7 | Built | |
| 8 | Built | A new destination or stop is chosen by searching only; Android can also choose it on the map |
| 9 | Built, **does not connect yet** | The chat server wants a token signed for the order. See `docs/chat.md` |
| 10 | Built, off in release builds | Only for a test server, and the driver's call reaches only an open app. See `docs/calls.md` on that branch |

Also carried over: Android c6b32dcb (the route server that answers from abroad), which came after the comparison. The
push token is still not sent to the server; see "Push notifications" below.

**Testing from abroad:** a file `Geo Go/Ride/Secrets.plist` on the Mac (git ignores it) with the text `TestLocation` =
`41.3193, 69.2595` makes a debug build behave as if the phone were in Tashkent. Without that line, and in release builds,
the phone's own place is used.

## Order of the work

One feature at a time, one commit each.

| # | Feature | Android commits | iOS before |
| --- | --- | --- | --- |
| 1 | Logging in and finding the server | 3e199a00, and iOS's own faults | **Broken** |
| 2 | Pickup address of the chosen point | 73c45e01 | **Broken** |
| 3 | Live driver and order status | f077a96f, 0d524348, 534ccc0c, 75877d03 | Partly, old server only |
| 4 | Driver details and photo | 354c685e, 5823bb41, part of 1f50e321 | Partly |
| 5 | Final price from the server | ad04e088 | Partly |
| 6 | Rating the driver, also after a restart | 6f20d93a, 8c4b3bec | **Missing**: nothing is sent |
| 7 | Cancel first, then ask why | 6f20d93a | Partly |
| 8 | Order details: route, "I'm coming", share position | 1f50e321 | Missing |
| 9 | Chat with the driver on the new server | 5e25e812, 4c553ac3 | Partly, on the Mac only |
| 10 | Calls in the app | b61c13c4 to 9bf3d980 | Missing |

1 and 2 come first because nothing after them can be tested without them. Calls come last because they are the largest
piece and need the order status, the driver and push to work first.

## Details

### 1. Logging in and finding the server

- The app asks `botmaker.uz:7777` which server belongs to the passenger's location (`NetworkService.swift`). On
  2026-12-25 it did not answer from two networks. Android asks `api.geogo.io`, which answered. Its answer has every field
  that `LinkData` needs.
- When a request gets no connection, `NetworkService.sendRequest` returns without telling the caller, so the loading sign
  stays for ever. Because of the point above, a new login probably stops at the first page.
- `MainViewModel.shared` reads the login once, when the app starts. After a first login it still has the empty one, so
  requests should fail until the app is restarted.
- Logging out clears all settings, and several screens read them with `!` (`ProfileImageView`, `getCurrencySymbol`). This
  can crash.
- Every answer from a server is printed to the log, the login key included. This has to stop.
- Android's splash fault (3e199a00) does not exist here: iOS reads the login state directly.

### 2. Pickup address

- `reverseLocation` builds its address as `saved ?? "" + "reverse"`. Swift reads this as `saved ?? ("" + "reverse")`, so
  the word is never added to a saved address. The server answers 404 without it and 200 with it.
- `locationHolder` then stays empty, and the order button reads its first element: a possible crash.
- As on Android before 73c45e01, the point of the order is the one the address server answers with, not the one the
  passenger chose, and a slow answer for an earlier point can replace a newer one.
- To do: always keep the chosen point, let a new lookup cancel the one before, and fall back to "Point on the map".

### 3. Live driver and order status

- iOS follows orders on the old socket (port 3007) only. The new address is already saved at login (`clientApiSocket`)
  and never used.
- To do: a Swift version of `OrderTrackingManager` and `TrackingAddress`, including `/tracking` for uz.geogo.io, the retry
  after 15 seconds, and an answer only for the order being followed. Regions without tracking keep the old socket.
- A status is lost when the driver has no rating: `SOrderInfo.driverRating` must be a number. The tracking server sends
  none.
- The car jumps from place to place. Android glides it, turns it the short way, and fades it when the driver stops
  sending (`TrackedCar`).
- The line already shortens behind the car. A new route is asked for at every position more than 100 m away, without a
  pause; Android waits 15 seconds between requests (`RouteProgress`).
- After a restart during an order, the map can be drawn before the order has loaded and is not drawn again (75877d03).
- iOS has a Live Activity on the lock screen, which Android does not. It stays and gets the new positions. While the app
  is suspended nothing updates it, since no push is set up.

### 4. Driver details and photo

- Present: car, plate, driver name, and a rating that comes from the old socket.
- The photo comes from one fixed server. Android asks the region's server first and then the common one.
- `getImageUrl` reads the first phone number with `!`: a crash when the driver has none (the fault of 5823bb41).
- Minutes to arrival come from a made-up 2 km when the distance is unknown. Android uses the route that is left.
- `convertTariff` gives an empty name when the server sends plain Russian ones.

### 5. Final price

- The rating sheet reads the order once, right after the ride. Android asks until the server says the ride is over (up to
  20 times, every 2 seconds), then shows the price minus the bonus, or a dash when no answer comes.
- iOS leaves out `cost.fixed`. The finish card on the lock screen shows a fixed bonus of "2000 uzs" for every ride.

### 6. Rating the driver

- **This version sends no rating at all.** The sheet's result goes to an empty function (`HomeScreen`), and
  the sheet always hands over 5 stars, whatever was chosen.
- To do: `POST /client/mobile/1.1/orders/{id}/feedback` with `{rate, comment}`, signed. A rating that cannot be sent is
  kept for a week.
- To do: remember running orders, and ask for the rating at the next start when a ride ended while the app was closed.

### 7. Cancelling

- The order is cancelled at once, but the reason sheet opens even when cancelling fails.
- The reasons come from `feed.geogo.io`, which did not answer, so the list is empty.
- To do: open the sheet only after the server has cancelled, keep the reasons in the app, and let the passenger skip it.

### 8. Order details

- Changing the destination and adding stops during the ride: the rows are there but do nothing. The request is `PUT`,
  without the pickup, and only in state 4. `GenerateResponse.swift` signs it as `POST`, which is wrong.
- "I'm coming": missing.
- "Show where I am": the switch exists but sends the position to the old socket. Android sends
  `PUT /orders/{id}/position` every 10 seconds, in states 2 and 3, for 15 minutes at most. iOS already has the
  background location mode and shows its own sign while the position is used.
- The arrival time in the route list is a fixed "10:32".

### 9. Chat

- GitHub's version uses `feed.geogo.io`, which did not answer. The driver app is on `chat.uz.taxi`.
- The Mac has an unfinished move to `chat.uz.taxi`. It covers messages, history, read marks and typing.
- Its sign-in has to change. It sends the passenger's login key as the chat token. The server expects a token signed for
  one order, and the login key must not leave the app.
- Android's way of signing needs a shared secret, which must not be in a public repository.

### 10. Calls in the app

- Today the button opens the chat, and the chat opens the phone's dialler.
- To reuse from UzDriver iOS (`UzDriver/Core/Voip`, commit 5c8daa2, three commits newer than the copy on the Mac): SIP,
  WebRTC, CallKit, call push, vibration, the call screen and its tests.
- To write anew: the passenger's side of the session and the login to the test server (Android `VoipSession`,
  `VoipCalls`, `PilotLogin`, `PilotSignIn`).
- Missing in the project: the WebRTC package, the microphone text, the `audio` and `voip` background modes, and push
  (`Geo Go.entitlements` is empty).
- Needed from the user: a call push certificate for GeoGo's own app id. UzDriver's does not work for it.
- Off in release builds, as on Android.

## Push notifications

iOS asks Firebase for a token and never sends it to the server (`registration/fcm`; Android does), and the app has no push
permission from Apple in its entitlements. No push about an order can arrive. It fits best before step 10.

## Not carried over

| Android | Why |
| --- | --- |
| Second Back to leave (4d479a70), call permissions page (1b1dcb47), foreground service | Android only |
| Route button crash (6af04337) | iOS keeps no such unset value |
| Bank card pictures (8378b8ac) | Part of card payment, which another person handles |

## Older gaps, outside this work

Android has these, iOS does not or only shows an empty button. They are not recent changes, so they are not in the order
above.

- Page of a past ride ("view order" does nothing) and repeating it
- Saved addresses, support chat (empty pages that nothing opens)
- Profile photo upload, dark theme, Georgian language
- Second order during a ride (the button does nothing)
- Baby chair (the row does nothing)
- Order for another person: name and phone are asked for, then not sent
- Deleting the account goes to `feed.geogo.io` without saying whose account it is

## Before building

- `Package.resolved` is ignored by git, and Mapbox and Socket.IO follow a branch, not a version. A fresh copy would get
  today's versions, which may not fit this code. The Mac's file has the versions that belong to it; it should be in git.
- The Mac had 7.9 GB free on 2026-12-25. A clean build with Mapbox and Firebase needs several of them.

## The look of the Android app

The user decided on 2026-12-25 that the iOS app gets the look of the Android redesign.

- Done: the login pages; the map with its pin and markers; the home sheet; address search; the order form with tariffs,
  wishes, comment and bonuses; the search for a driver; the ride with its details; cancelling and rating.
  The colours are in `Design/Look.swift`, the shared pieces in `Design/MapPieces.swift` and `Design/RouteCard.swift`.
- Not done: the menu and what opens from it (trips, news, discount, profile, about), chat, card payment.
- Android has these and iOS does not: choosing the destination with the pin on the map, ordering a second car, and
  taking a single stop out of an order.
- "Order another person" stays on the phone in both apps: neither sends the name and the number to the server.

Changed on the way: wishes and the comment now reach the order; the chosen tariff no longer falls back to the first one
when the list is loaded again; the pin comes down when the map stops moving, not when all of it has loaded.
