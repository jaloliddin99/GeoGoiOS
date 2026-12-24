# Web: Order Editing and Second Order

This document is for the web developer implementing the user flow where a client already has an active order and wants either to edit that order route or place another order.

## Scope

There are two separate product actions:

1. Edit the route of the current active order.
2. Create another order while the user already has an active order.

These should not be mixed together.

## 1. Edit Current Active Order Route

Use this when the user wants to add/change a stop for the order that already exists.

This is the feature Android has wired for "add another ride / add second place" while the user is already in an active order screen.

### Endpoint

```http
POST /api/client/mobile/1.0/orders/{orderId}/route
```

### HMAC Signing

Sign the request as:

```text
method: POST
path: /api/client/mobile/1.0/orders/{orderId}/route
```

### Headers

```http
Content-Type: application/json; charset=utf-8
Accept-Language: {language}
Hive-Profile: {profile}
X-Hive-GPS-Position: {lat lon}
Date: {hmacDate}
Authentication: {hmac}
```

`X-Hive-GPS-Position` should be the user's current GPS position as:

```text
41.311081 69.240562
```

### Request Body

Send the complete updated route array.

```json
{
  "route": [
    {
      "address": {
        "name": "Pickup address",
        "components": [
          {
            "level": 9,
            "name": "Pickup component"
          }
        ],
        "types": {
          "pointType": null,
          "aliasType": null
        },
        "position": {
          "lat": 41.3397592,
          "lon": 69.2901301
        }
      },
      "entrance": null,
      "flat": null,
      "comment": null,
      "pickupPointId": null
    },
    {
      "address": {
        "name": "Added stop or destination",
        "components": [
          {
            "level": 9,
            "name": "Destination component"
          }
        ],
        "types": {
          "pointType": null,
          "aliasType": null
        },
        "position": {
          "lat": 41.3097592,
          "lon": 69.2101301
        }
      },
      "entrance": null,
      "flat": null,
      "comment": null,
      "pickupPointId": null
    }
  ]
}
```

### Important Behavior

The route body should represent the full route after editing, not only the new stop.

Example:

- Before edit: pickup -> destination
- User adds a stop: pickup -> stop -> destination
- Request should send all three points.

The backend should recalculate route, distance, ETA, and price if those values depend on the updated route.

### Response

Android treats any successful HTTP status as success and does not require a structured response body.

Acceptable backend responses:

```http
200 OK
```

or:

```http
204 No Content
```

If the backend returns JSON, web can refresh order details after success.

## 2. Create Another Order While User Already Has an Active Order

Use this when the user wants a separate new order, not just a new stop on the existing order.

The mobile clients use the normal order creation endpoint for order creation:

```http
POST /api/client/mobile/4.0/orders
```

### HMAC Signing

Sign the request as:

```text
method: POST
path: /api/client/mobile/4.0/orders
```

### Request Body

Use the same create-order payload documented in `docs/order-creation.md`.

Minimum important fields:

```json
{
  "route": [
    {
      "address": {
        "name": "Pickup address",
        "position": {
          "lat": 41.3397592,
          "lon": 69.2901301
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
        "position": {
          "lat": 41.3097592,
          "lon": 69.2101301
        }
      },
      "entrance": null,
      "flat": null,
      "comment": null,
      "pickupPointId": null
    }
  ],
  "service": {
    "id": 1
  },
  "options": [],
  "paymentMethod": {
    "kind": "cash"
  },
  "bonus": 0
}
```

Exact `service`, `options`, `paymentMethod`, bonuses, and tariff-related fields should follow the normal create-order flow.

### Important Behavior

Creating another order means:

- Do not call `/orders/{orderId}/route`.
- Do call `POST /api/client/mobile/4.0/orders`.
- Keep the existing active order ID.
- Store the new order ID returned by the create-order response.
- The UI should let the user switch between active orders if more than one is returned by the backend.

### Active Orders

To fetch current active orders:

```http
GET /api/client/mobile/2.0/orders
```

The web client should not assume there is only one active order. If the backend returns multiple orders, show them as separate active orders.

## Decision Rule for Web

Use this rule in the UI:

```text
If the user is changing stops/destination of the existing ride:
    POST /api/client/mobile/1.0/orders/{orderId}/route

If the user is booking a separate ride while another ride exists:
    POST /api/client/mobile/4.0/orders
```

## Notes From Mobile

Android has both relevant UI paths:

- Editing the active route calls `/orders/{orderId}/route`.
- Pressing the add-order button returns the user to normal order creation and then calls `/orders`.

iOS currently has visible add buttons, but those buttons are not wired to backend calls yet.
