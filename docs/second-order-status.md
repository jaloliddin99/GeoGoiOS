# Geo Go Second Order / Add Another Ride Status

This document describes whether the current iOS client implements a “second order”, “add another ride”, or “add second place” flow.

For the Android passenger implementation, see `docs/android-add-another-ride.md`.

## Short Answer

The current iOS app does not implement a complete second-order flow.

There are UI labels and placeholder buttons for adding another order/place, but no code path currently creates a second active order or edits an active order route from those buttons.

The Android passenger app does implement the related active-route editing endpoint:

```http
POST /api/client/mobile/1.0/orders/{orderId}/route
```

That Android feature edits the current active order route; it does not create a second simultaneous order.

## What Exists in the UI

### Driver Found Screen Button

In `DriverFoundView`, the active-order screen shows a plus button:

```text
add_second_space
```

Localized labels:

- English: `Add Second Place`
- Russian: `Заказать ещё`
- Uzbek: `Yana bitta chaqirish`
- Karakalpak: `Yana bir ret chaqırıw`

Current implementation:

```swift
private var addButton: some View {
    Button(action: {}) {
        interactionButtonView(iconName: "plus", label: "add_second_space".localize())
    }
    .frame(maxWidth: .infinity)
}
```

The action is empty. Tapping this button does not call an API, open a search screen, edit the current order, or create a new order.

### Ride Details “Add Stops” Row

In `OrderRoute`, the route details UI includes a row:

```text
add_stops
```

Current behavior:

- It is displayed as a route row with a plus icon.
- It has no tap handler.
- It does not open address search.
- It does not call route-edit APIs.

## What Exists in API Helper Code

`GenerateResponse.generateHmacDataForOrderId` contains helper cases for route and option editing:

```swift
case "editOrderRoute":
    method = "POST"
    pathSuffix = "orders/\(orderId)/route"

case "editOptions":
    method = "POST"
    pathSuffix = "orders/\(orderId)/options"
```

These would generate URLs like:

```http
POST /api/client/mobile/1.0/orders/{orderId}/route
POST /api/client/mobile/1.0/orders/{orderId}/options
```

However, the current codebase does not call these helper cases. There are no implemented `editOrderRoute` or `editOptions` request methods in `MainViewModel`.

## What Is Implemented Instead

### Initial Order With Multiple Stops

The app does support multiple route points before creating the first order.

Before order creation:

- `locationHolder` stores selected pickup/destination points.
- The first point is pickup.
- Later points are destinations/stops.
- The UI allows adding destinations while `status == 1`.
- The app limits visible add behavior to fewer than 4 total route points.

Create-order payload sends all selected route points:

```json
{
  "route": [
    {
      "address": {
        "name": "Pickup address",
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
        "name": "First destination",
        "position": {
          "lat": 41.3275,
          "lon": 69.281
        }
      },
      "entrance": null,
      "flat": null,
      "comment": null,
      "pickupPointId": null
    },
    {
      "address": {
        "name": "Second destination",
        "position": {
          "lat": 41.33,
          "lon": 69.29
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

This is not a second order. It is a single order with multiple route points.

### Active Order Detection

On app start/home init, the app calls:

```http
GET /api/client/mobile/2.0/orders
```

It picks the order with the maximum `state` and treats that as the current active order:

```swift
if let order = res.max(by: { $0.state < $1.state }) {
    DataHolder.orderId = order.id
    getOrderDetails(orderId: order.id)
}
```

The client is currently built around one active order ID in global state:

```swift
DataHolder.orderId
```

There is no list or state model for multiple simultaneous active orders.

## “Order Another Person” Is Separate

The wishes screen includes:

```text
order_another_person
```

This opens `DialogAnotherPerson`, where the user can enter a name and phone number.

Current implementation status:

- The name and phone are stored only in local SwiftUI state.
- They are not copied into `CreateOrderRequest`.
- `CreateOrderRequest` has no passenger/second-user field.
- No backend request includes this data.

So “order another person” is also not currently wired into backend order creation.

## Backend Contract Status

There is currently no active backend contract for:

- Creating a second simultaneous order.
- Adding a second order while one is active.
- Editing an active order route from the “add stops” row.
- Sending another passenger’s name/phone in create-order.

The only backend-supported behavior used by the app today is:

```http
POST /api/client/mobile/4.0/orders
```

for the first/current order, with optional multiple route points included at creation time.

## Potential Future Contract

If the second-order/add-stop feature is implemented later, likely backend endpoints already hinted by helper code are:

```http
POST /api/client/mobile/1.0/orders/{orderId}/route
POST /api/client/mobile/1.0/orders/{orderId}/options
```

A possible route-edit payload would probably reuse the existing route structure:

```json
{
  "route": [
    {
      "address": {
        "name": "Pickup address",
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
        "name": "New stop",
        "position": {
          "lat": 41.33,
          "lon": 69.29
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

This payload is not currently sent by the app; it is only a suggested shape based on existing models.

## Compatibility Notes

- Backend should not expect the current app to call second-order APIs.
- Backend should not expect active route edits from the current app.
- Backend should support multiple route points in initial order creation.
- Backend should treat “another person” data as not implemented in the current client.
- If backend returns multiple active orders, the current app will not manage them independently; it picks one order by maximum `state`.
