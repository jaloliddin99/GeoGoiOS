# Geo Go Bonus Usage

This document describes how the current iOS client displays and applies user bonuses during order creation.

## Is Bonus Usage Implemented?

Yes. The app supports using bonuses when creating an order.

The feature has two separate UI flows:

1. Bonus display/info: shows the user balance and bonus program text.
2. Bonus redemption: lets the user enter a bonus amount before creating an order.

Only the redemption flow sends bonus usage to the backend. It does this through the `useBonuses` field in the create-order request.

## Data Model

The app expects the bonus endpoint to return:

```json
{
  "balance": 5000,
  "capabilities": {
    "type": "min-max",
    "min": 1000,
    "max": 2000,
    "options": null
  }
}
```

Swift model:

```swift
struct BonusResponse: Codable {
    let balance: Double
    let capabilities: Capabilities
}

struct Capabilities: Codable {
    var type: String
    var min: Double
    var max: Double
    var options: [Double]?
}
```

## Fetching Bonus Balance

The app fetches bonuses from:

```http
GET /api/client/mobile/2.1/bonuses
```

Headers:

```http
X-Hive-GPS-Position: {latitude} {longitude}
Hive-Profile: 17db57a7034701b697c8845c7f508d89
Date: {rfc1123-gmt-date}
Authentication: {hmac}
```

Notes:

- This request is called during `MainViewModel.initMain()`.
- The app sends the current location in `X-Hive-GPS-Position`.
- The current implementation does not send `Accept-Language` on the bonuses request.
- On failure, the app silently keeps the default local value:

```json
{
  "balance": 0,
  "capabilities": {
    "type": "min-max",
    "min": 0,
    "max": 0
  }
}
```

## Bonus Display Flow

On the home screen, the app displays the current bonus balance in `BonusHomeItem`.

When the user taps the bonus widget:

1. The app calls the tariff/service endpoint again.
2. It parses bonus program text from tariff descriptions.
3. It opens `DialogBonus`.

This screen is informational. It shows:

- Bonus balance.
- A localized label from tariff description.
- Bonus program steps/titles/descriptions parsed from tariff metadata.

No order is created from this dialog and no bonus amount is sent to the backend here.

## Bonus Redemption Flow During Order Creation

When the user has selected a route and tariff, the order button opens `DialogSelectBonus`.

The app shows:

- Current bonus balance.
- Minimum allowed redemption amount from `capabilities.min`.
- Maximum allowed redemption amount from `capabilities.max`.
- A numeric input for the bonus amount.
- Two actions:
  - Create order without bonuses.
  - Create order with bonuses.

### Client-Side Validation

The “order with bonus” button is disabled when:

```text
balance == 0
```

or when:

```text
enteredAmount < capabilities.min
enteredAmount > capabilities.max
```

The current app validates against min/max only. Backend must still validate:

- User balance.
- Whether bonuses are allowed for the selected tariff/payment method/location.
- Min/max rules.
- Whether the order total can accept that bonus amount.

### Auto-Fill Behavior

The magnet button fills the input with:

- `capabilities.max`, when `balance > capabilities.max`.
- `balance`, when `balance <= capabilities.max` and `balance >= capabilities.min`.

If the balance is below `capabilities.min`, auto-fill does not set an amount and the bonus order button remains disabled.

## Create Order Without Bonuses

If the user chooses “no bonus order”, the app sends `useBonuses` as `null`/omitted by JSON encoding.

Example:

```json
{
  "paymentMethod": {
    "kind": "cash",
    "id": "191000000026125",
    "name": "Beznal",
    "enoughMoney": true
  },
  "tariff": 1001,
  "options": [],
  "route": [
    {
      "address": {
        "name": "Pickup address",
        "components": null,
        "types": null,
        "position": {
          "lat": 41.321307,
          "lon": 69.26438
        }
      },
      "entrance": null,
      "flat": null,
      "comment": null,
      "pickupPointId": null
    },
    {
      "address": {
        "name": "Destination address",
        "components": null,
        "types": null,
        "position": {
          "lat": 41.3275,
          "lon": 69.281
        }
      },
      "entrance": null,
      "flat": null,
      "comment": null,
      "pickupPointId": null
    }
  ],
  "time": {
    "type": "absolute",
    "value": "2026-05-31 13:17"
  },
  "comment": "",
  "fixCost": null,
  "useBonuses": null,
  "disableSms": null,
  "disableVoice": null,
  "enablePushUpdates": true,
  "estimationToken": null
}
```

## Create Order With Bonuses

If the user chooses “order with bonus”, the app sends the entered amount as `useBonuses`.

Endpoint:

```http
POST /api/client/mobile/4.0/orders
```

Relevant request field:

```json
{
  "useBonuses": 2000
}
```

Full example:

```json
{
  "paymentMethod": {
    "kind": "cash",
    "id": "191000000026125",
    "name": "Beznal",
    "enoughMoney": true
  },
  "tariff": 1001,
  "options": [],
  "route": [
    {
      "address": {
        "name": "Pickup address",
        "components": null,
        "types": null,
        "position": {
          "lat": 41.321307,
          "lon": 69.26438
        }
      },
      "entrance": null,
      "flat": null,
      "comment": null,
      "pickupPointId": null
    },
    {
      "address": {
        "name": "Destination address",
        "components": null,
        "types": null,
        "position": {
          "lat": 41.3275,
          "lon": 69.281
        }
      },
      "entrance": null,
      "flat": null,
      "comment": null,
      "pickupPointId": null
    }
  ],
  "time": {
    "type": "absolute",
    "value": "2026-05-31 13:17"
  },
  "comment": "",
  "fixCost": null,
  "useBonuses": 2000,
  "disableSms": null,
  "disableVoice": null,
  "enablePushUpdates": true,
  "estimationToken": null
}
```

Expected success response:

```json
{
  "id": 191000123456789
}
```

After success, the app immediately calls order details.

## Order Details and History

The order details model includes:

```json
{
  "usedBonuses": 2000
}
```

The trip history completion model is also expected to include used bonus information. The app copies `usedBonuses` into the short order history item after fetching finished order details.

Backend should return the actual accepted/applied bonus amount, not just echo the client request. This matters when the backend clamps, rejects, or recalculates the bonus amount.

## Error Handling Expectations

The current app does not show detailed backend validation errors for bonus usage. It treats non-2xx responses as a generic invalid response and does not parse an error body.

Backend should prefer returning clear status codes:

- `400` for invalid bonus amount or below/above allowed bounds.
- `401`/`403` for auth/user issues.
- `409` if bonus state changed between fetch and create.
- `422` if bonuses cannot be applied to the selected tariff/order/payment method.

For the current app experience, a successful order creation should only happen if the bonus amount was accepted.

## Backend Compatibility Checklist

- `GET /api/client/mobile/2.1/bonuses` returns `balance`, `capabilities.type`, `capabilities.min`, and `capabilities.max`.
- `capabilities.options` may be omitted or null; the current app does not use it.
- `balance`, `min`, `max`, and `useBonuses` are numeric values.
- `POST /api/client/mobile/4.0/orders` accepts `useBonuses` as null or a positive number.
- Server validates bonus amount even if the client already checked min/max.
- Order details/history return `usedBonuses` with the actual applied amount.
- If bonus usage fails, order creation should fail instead of creating an order without bonuses silently.
