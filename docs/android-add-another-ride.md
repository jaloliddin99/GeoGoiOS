# Android Add Another Ride / Active Route Editing

This document describes the Android client implementation for the feature labeled as adding another ride, adding a second place, or editing the route while an order is already active.

## Short Answer

The Android passenger app implements this as an active order route edit, not as a separate second `POST /orders` create request.

When the user is already in the order/searching flow, Android can send a full replacement route to:

```http
POST /api/client/mobile/1.0/orders/{orderId}/route
```

The current iOS app has helper code for this endpoint but does not call it yet.

## Android Project Source

Passenger app checked:

```text
/Users/jaloliddinabdullaev/StudioProjects/client
```

Relevant files:

```text
app/src/main/java/io/geo/go/ui/main/main/MapActivity.kt
app/src/main/java/io/geo/go/ui/dialog/editOrderRoute/EditOrderRouteDialog.kt
app/src/main/java/io/geo/go/ui/dialog/selectAddress/SelectAddressMapFragment.kt
app/src/main/java/io/geo/go/ui/main/main/ActivityMapViewModel.kt
app/src/main/java/io/geo/go/repository/NetworkRepository.kt
app/src/main/java/io/geo/go/data/remote/ApiInterface.kt
app/src/main/java/io/geo/go/utils/extentions/GenerateResponse.kt
app/src/main/java/io/geo/go/model/orderHistory/ClientAddress.kt
```

## User Flow

During active order/searching mode, `MapActivity.searchCarMode()` shows the active route list:

```kotlin
orderGo.recyclerview.adapter = AddressAdapter(addressList) { pos, address ->
    EditOrderRouteDialog(pos, lang, addressList) { controller() }
        .show(supportFragmentManager, "editOrder")
}
```

Tapping a route row opens `EditOrderRouteDialog`.

From there, the user can:

- Search for an address.
- Open map address selection via `SelectAddressMapFragment`.
- Save the changed route.

On success, the dialog calls the provided listener, refreshes the controller state, and dismisses.

## Backend Endpoint

Android signs and calls:

```http
POST /api/client/mobile/1.0/orders/{orderId}/route
```

HMAC signing path:

```text
/api/client/mobile/1.0/orders/{orderId}/route
```

URL construction in Android:

```kotlin
val responseUrl = "$mainUrl/client/mobile/1.0/orders/$orderId/route"
```

Repository call:

```kotlin
generateResponse.generateHmacDataForOrderId(
    id = "editOrderRoute",
    orderId = Constants.orderId
)
```

## Headers

Android sends the same order-auth style headers used elsewhere:

```http
Content-Type: application/json; charset=utf-8
Accept-Language: {language}
Hive-Profile: {profile}
X-Hive-GPS-Position: {lat lon}
Date: {hmacDate}
Authentication: {hmac}
```

`X-Hive-GPS-Position` is built from the current device location:

```kotlin
"${latLng.latitude} ${latLng.longitude}"
```

## Request Body

Android wraps the route in `RequestEditRoute`:

```kotlin
data class RequestEditRoute(
    val route: List<ClientAddress>?
)
```

Each item uses `ClientAddress`:

```kotlin
data class ClientAddress(
    val address: SearchedAddress,
    val entrance: String?,
    val flat: String?,
    val comment: String?,
    val pickupPointId: Long?
)
```

Address model:

```kotlin
data class SearchedAddress(
    val name: String,
    val components: ArrayList<SearchComponent>?,
    val types: AddressTypes?,
    val position: SearchPosition?
)
```

Position model:

```kotlin
data class SearchPosition(
    val lat: Double,
    val lon: Double
)
```

Expected JSON shape:

```json
{
  "route": [
    {
      "address": {
        "name": "Start address",
        "components": [
          {
            "level": 9,
            "name": "Address component"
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
        "name": "New destination or stop",
        "components": [
          {
            "level": 9,
            "name": "Address component"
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

## Response Handling

Android declares the response as nullable text:

```kotlin
Response<String?>
```

The client does not parse a structured body. It treats HTTP success as success:

```kotlin
if (it.isSuccessful) {
    editOrderRouteResponse.postValue(Resource.success("Success"))
} else {
    editOrderRouteResponse.postValue(Resource.error(it.errorBody().toString(), null))
}
```

Backend can return an empty body or plain string, as long as the HTTP status is successful.

## Relationship to “Second Order”

Based on the Android implementation, this feature should be documented as route editing for the current active order.

It does not create a second simultaneous order. It modifies the route of the order referenced by:

```text
Constants.orderId
```

The client sends the complete updated route array. Backend should treat the body as the desired full route state for the active order, not just a single appended stop, unless the backend contract explicitly says otherwise.

## Current Android Caveat

The Android flow has the endpoint wired, but parts of the address-selection code currently contain hardcoded sample addresses in `EditOrderRouteDialog` and `SelectAddressMapFragment`.

That means backend integration is present, but QA should verify whether the production UI sends the actual selected address or placeholder/demo coordinates in the tested build.

## iOS Comparison

iOS has matching helper cases:

```swift
case "editOrderRoute":
    method = "POST"
    pathSuffix = "orders/\(orderId)/route"
```

But iOS does not currently call this helper from the active-order UI. The visible `add_second_space` and `add_stops` controls are placeholders in the current iOS implementation.

## Backend Requirements

Backend should support:

- `POST /api/client/mobile/1.0/orders/{orderId}/route`
- HMAC signing over `POST` and `/api/client/mobile/1.0/orders/{orderId}/route`
- `route` as an array of `ClientAddress` objects
- Full active-route replacement or clearly defined append behavior
- Empty/string success response
- Recalculation of order route, distance, ETA, and price if required by business rules
- Driver/client event updates after the route changes, if sockets or polling depend on updated order details

Backend should not assume this Android feature is a new order creation request.
