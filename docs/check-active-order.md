# Check Whether User Has an Active Order

This document describes how the client checks whether the current user already has an active order.

## Endpoint

```http
GET /api/client/mobile/2.0/orders
```

This endpoint returns the user's current active orders.

## HMAC Signing

Sign the request as:

```text
method: GET
path: /api/client/mobile/2.0/orders
```

## Headers

```http
Accept-Language: {language}
Hive-Profile: {profile}
Date: {hmacDate}
Authentication: {hmac}
```

The iOS client does not send `X-Hive-GPS-Position` for this request.

## Response

The response is an array of short order objects:

```json
[
  {
    "id": 123456,
    "state": 2,
    "route": [
      {
        "name": "Pickup address",
        "position": {
          "lat": 41.3397592,
          "lon": 69.2901301
        }
      },
      {
        "name": "Destination address",
        "position": {
          "lat": 41.3097592,
          "lon": 69.2101301
        }
      }
    ],
    "assignee": null,
    "time": null,
    "needsProlongation": false,
    "cost": {
      "type": "fixed",
      "amount": 25000,
      "calculation": "fixed"
    },
    "toPay": 25000,
    "total": 25000,
    "usedBonuses": 0
  }
]
```

Important fields:

- `id`: order ID used for details, route editing, canceling, chat, and socket updates.
- `state`: current order state/status.
- `route`: pickup and destination/stop addresses.
- `assignee`: driver/car info when a driver is assigned.
- `cost`, `toPay`, `total`, `usedBonuses`: payment/cost summary values when available.

## How to Determine Whether the User Has an Order

Use the response array length:

```text
if response is empty:
    user has no active order

if response has one or more items:
    user has active order(s)
```

## Follow-Up: Get Full Order Details

After selecting an order ID, fetch its full details:

```http
GET /api/client/mobile/1.0/orders/{orderId}
```

Sign the details request as:

```text
method: GET
path: /api/client/mobile/1.0/orders/{orderId}
```

Use the same auth headers:

```http
Accept-Language: {language}
Hive-Profile: {profile}
Date: {hmacDate}
Authentication: {hmac}
```

## Current iOS Behavior

The iOS app calls `GET /api/client/mobile/2.0/orders` when the home screen/view model initializes.

If the returned list is not empty, iOS chooses one order using the highest `state` value:

```swift
if let order = res.max(by: { $0.state < $1.state }) {
    DataHolder.orderId = order.id
    getOrderDetails(orderId: order.id)
}
```

If the returned list is empty, iOS does not set an active order and stays in the normal order creation flow.

## Web Recommendation

For the web app, do not assume there is only one active order.

Recommended behavior:

- If the response is empty, show the normal order creation screen.
- If the response has one order, open/show that order.
- If the response has multiple orders, show an active orders list and let the user select which order to manage.

This is especially important for the "second order" flow, where the user may have more than one active order.

## Related Actions

After an active order is found:

- Edit route: `POST /api/client/mobile/1.0/orders/{orderId}/route`
- Cancel order: `DELETE /api/client/mobile/1.0/orders/{orderId}`
- Get order details: `GET /api/client/mobile/1.0/orders/{orderId}`
- Create another order: `POST /api/client/mobile/4.0/orders`
