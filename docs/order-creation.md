# Geo Go Client Order Creation

This document describes the current iOS client flow for creating a passenger order. It is written for backend/API teams and reflects the Swift code in the `Geo Go` app.

## High-Level Flow

1. The app resolves backend links from the bootstrap endpoint and stores `clientApi`, `reverse`, `search`, `route`, socket URLs, and locale settings in `UserDefaults`.
2. The user selects pickup and destination points. The app keeps these in `locationHolder`.
3. When at least 2 route points exist, the app requests available services/tariffs.
4. For every returned tariff, the app requests an estimate and nearby drivers.
5. The user selects a tariff, payment method, optional wishes/options, and optional bonus amount.
6. The app creates the order with `POST /api/client/mobile/4.0/orders`.
7. After success, the app requests order details and starts listening to socket updates for that order.

## Authentication

Most client API calls use HMAC authentication.

Required headers:

```http
Accept-Language: en | uz | ru | kaa
Hive-Profile: 17db57a7034701b697c8845c7f508d89
Date: Sun, 31 May 2026 11:17:55 GMT
Authentication: hmac {userId}:{nonce}:{digest}
```

For location-dependent calls, the app also sends:

```http
X-Hive-GPS-Position: {latitude} {longitude}
```

Signature input:

```text
{HTTP_METHOD}{API_PATH}{DATE}{NONCE}
```

Digest:

```text
base64(HMAC-SHA256(secret=userLoginKeyBase64, data=signatureInput))
```

Authentication header format:

```text
hmac {userLoginId}:{nonce}:{digest}
```

Important: `API_PATH` includes `/api`, for example `/api/client/mobile/4.0/orders`, even though the stored base URL already ends with `/api`.

## Pre-Create Endpoints

### Get Available Service/Tariffs

```http
POST /api/client/mobile/1.1/service
```

Headers:

```http
Accept-Language: {lang}
Hive-Profile: 17db57a7034701b697c8845c7f508d89
X-Hive-GPS-Position: {pickupLat} {pickupLon}
Date: {rfc1123-gmt-date}
Authentication: {hmac}
```

Request:

```json
{
  "prevServiceId": "",
  "paymentMethod": {
    "kind": "cash",
    "id": null,
    "name": null,
    "enoughMoney": null
  }
}
```

Expected response shape:

```json
{
  "kind": "Basic",
  "serviceId": "001",
  "settings": {
    "cardPaymentAllowed": true,
    "dispatcherCall": {
      "allow": "Yes",
      "number": "123-456-7890"
    },
    "mainInterface": "iOS"
  },
  "tariffs": [
    {
      "id": 1001,
      "name": "tariffNameEn:Econom@...",
      "icon": "car_econom",
      "description": "TitleEn:Convenient fare...",
      "options": [
        {
          "id": 201,
          "name": "1",
          "value": 5,
          "mandatory": false
        }
      ],
      "minCost": 10000,
      "cost": 12000,
      "costChangeAllowed": true,
      "costChangeStep": 1000,
      "hint": null,
      "showEstimation": true
    }
  ]
}
```

The app stores the first tariff as the default selected tariff and later sends the selected tariff ID as `tariff`.

### Estimate Ride

```http
POST /api/client/mobile/2.0/estimate
```

Request:

```json
{
  "tariff": 1001,
  "paymentMethod": {
    "kind": "cash",
    "id": null,
    "name": null,
    "enoughMoney": null
  },
  "options": [201],
  "route": [
    {
      "lat": 41.321307,
      "lon": 69.26438,
      "type": "Pickup address"
    },
    {
      "lat": 41.3275,
      "lon": 69.281,
      "type": "Destination address"
    }
  ]
}
```

Expected response:

```json
{
  "cost": {
    "type": "1001",
    "amount": 15000,
    "modifier": {
      "type": "add",
      "value": 2000
    },
    "calculation": "..."
  },
  "distance": 3200
}
```

The app matches `cost.type` against the tariff ID string and updates the displayed fare.

### Nearby Drivers

```http
POST /api/client/mobile/2.0/drivers
```

Request:

```json
{
  "paymentMethod": {
    "kind": "cash"
  },
  "tariff": 1001
}
```

The app uses the response to estimate arrival time and disables the create-order button when no drivers are available.

### Bonuses

```http
GET /api/client/mobile/2.1/bonuses
```

Expected response:

```json
{
  "balance": 5000,
  "capabilities": {
    "type": "min-max",
    "min": 1000,
    "max": 2000
  }
}
```

If the user chooses bonuses, the selected amount is sent as `useBonuses`. If no bonuses are used, `useBonuses` is omitted/null.

## Create Order Endpoint

```http
POST /api/client/mobile/4.0/orders
```

Headers:

```http
Accept-Language: {lang}
X-Hive-GPS-Position: {pickupLat} {pickupLon}
Hive-Profile: 17db57a7034701b697c8845c7f508d89
Date: {rfc1123-gmt-date}
Authentication: {hmac}
Content-Type: application/json
```

Success response:

```json
{
  "id": 191000123456789
}
```

The app expects HTTP 2xx and a JSON object with an `id` field. On success, it saves the ID as the active order ID and immediately calls order details.

## Create Order Request Schema

```json
{
  "paymentMethod": {
    "kind": "cash",
    "id": "191000000026125",
    "name": "Beznal",
    "enoughMoney": true
  },
  "tariff": 1001,
  "options": [201],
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

### Field Notes

| Field | Type | Required by app | Notes |
| --- | --- | --- | --- |
| `paymentMethod.kind` | string | yes | `"cash"` or `"credit_card"`. |
| `paymentMethod.id` | string/null | app sends value | Current app sends `"191000000026125"` when `Constants.paymentMethod` has been initialized. |
| `paymentMethod.name` | string/null | app sends value | Current value is `"Beznal"`. |
| `paymentMethod.enoughMoney` | bool/null | app sends value | Current value is `true`. |
| `tariff` | int64 | yes | Selected tariff ID from service response. |
| `options` | int64 array | yes | Can be empty. Includes selected tariff option IDs. |
| `route` | array | yes | Minimum 2 points: pickup and destination. App allows up to 4 points. |
| `route[].address.name` | string | yes | User-facing address label. |
| `route[].address.position.lat` | double | yes | Latitude. |
| `route[].address.position.lon` | double | yes | Longitude. |
| `time.type` | string | yes | Always `"absolute"` in current app. |
| `time.value` | string | yes | Local formatted time: `yyyy-MM-dd HH:mm`. |
| `comment` | string/null | optional | Comes from the wishes/comment dialog. Empty string when not set. |
| `fixCost` | double/null | optional | Currently null. |
| `useBonuses` | double/null | optional | Sent only when user applies bonuses. |
| `disableSms` | bool/null | optional | Currently null. |
| `disableVoice` | bool/null | optional | Currently null. |
| `enablePushUpdates` | bool/null | app sends true | Current app sends `true`. |
| `estimationToken` | string/null | optional | Currently null. |

## Options Behavior

The app builds `options` from global selected options:

1. If `DataHolder.complainOptions` maps to a tariff option whose `name` is `"1"` through `"5"`, that option ID is included.
2. If payment method is cash, card option ID `191000154796099` is removed.
3. If payment method is card, card option ID `191000154796099` is appended.

Backend should tolerate duplicate option IDs defensively because the current app appends into shared state and does not always deduplicate.

## Payment Method Behavior

The payment method selector stores one of:

```text
cash
credit_card
```

For card payment, the app also appends option ID `191000154796099`.

The current iOS code sets `Constants.paymentMethod` to:

```json
{
  "kind": "cash or credit_card",
  "id": "191000000026125",
  "name": "Beznal",
  "enoughMoney": true
}
```

Backend should primarily trust `paymentMethod.kind` and validate the payment method/card on the server side.

## Route Behavior

Each selected UI address becomes a `ClientAddress`:

```json
{
  "address": {
    "name": "Address label",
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
}
```

The first route item is pickup. Later route items are destinations/stops.

## Post-Create Calls

After `POST /api/client/mobile/4.0/orders` returns an ID, the app calls:

```http
GET /api/client/mobile/1.0/orders/{orderId}
```

Expected order-details response includes:

```json
{
  "state": 2,
  "route": [
    {
      "point": {
        "info": {
          "alias": null,
          "house": null
        },
        "coordinates": {
          "lon": 69.26438,
          "lat": 41.321307
        }
      }
    }
  ],
  "assignee": {
    "car": {
      "alias": null,
      "brand": "Chevrolet",
      "model": "Cobalt",
      "color": "white",
      "regNum": "01A123AA"
    },
    "location": {
      "lat": 41.32,
      "lon": 69.26
    },
    "call": {
      "allow": "Yes",
      "numbers": ["+998901234567"]
    }
  },
  "options": [201],
  "time": "2026-05-31T13:17:00.000",
  "comment": "",
  "distance": 3200,
  "cost": {
    "type": "1001",
    "amount": 15000,
    "calculation": "..."
  },
  "usedBonuses": 0,
  "paymentMethod": {
    "kind": "cash"
  }
}
```

## Socket Behavior After Create

The app connects to:

```text
http://185.224.219.1:3007
```

It emits:

```text
listen-order
```

Payload:

```json
{
  "orderId": 191000123456789,
  "departureLocation": [41.321307, 69.26438]
}
```

The app expects `listen-order` events containing an order status. It maps backend order statuses to UI states:

| Backend `orderStatus` | App UI state |
| --- | --- |
| `1` | searching / order created |
| `2` | driver assigned / driving to pickup |
| `3` | driver arrived or waiting |
| `4` | ride in progress |
| `5` | finished, show rating |
| `6` | reset to default |
| `7` | reset to default |

When status is `2`, the app starts listening for:

```text
update-driver-location
```

## Cancel Endpoint

If the user cancels:

```http
DELETE /api/client/mobile/1.0/orders/{orderId}
```

The app expects a 2xx response body that can decode as:

```json
{
  "dummy": null
}
```

## Backend Compatibility Checklist

- Return valid JSON for all 2xx responses; the app treats decode failure as invalid data.
- Keep `CreateOrderResponse.id` as an integer.
- Accept nullable fields in create payload.
- Accept route address objects with `components` and `types` as null.
- Accept `time.value` in `yyyy-MM-dd HH:mm` format.
- Validate bonuses server-side against `/bonuses` capabilities.
- Deduplicate or validate option IDs server-side.
- Do not rely only on client `paymentMethod.id`; validate by authenticated user.
- Return order detail immediately after create, because the app calls it right away.
- Keep socket status values compatible with the mapping above.
