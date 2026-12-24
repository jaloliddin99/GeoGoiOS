# Geo Go Tariffs, Pricing, Options, and Payment Options

This document describes how the current iOS client uses tariffs, estimates, price-increase data, ride options, and payment options.

## Summary

The app gets available tariffs from:

```http
POST /api/client/mobile/1.1/service
```

Then, for each tariff, it calls:

```http
POST /api/client/mobile/2.0/estimate
POST /api/client/mobile/2.0/drivers
```

The tariff list provides base tariff metadata and available option IDs. The estimate endpoint provides the displayed fare and price-increase modifier. Payment method is sent as `paymentMethod.kind`, but card payment is also represented through a specific option ID:

```text
191000154796099
```

## Get Available Service/Tariffs

Endpoint:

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
Content-Type: application/json
```

Request:

```json
{
  "prevServiceId": "",
  "paymentMethod": {
    "kind": "cash",
    "id": "191000000026125",
    "name": "Beznal",
    "enoughMoney": true
  }
}
```

Expected response:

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
      "name": "tariffNameUz:Ekonom@tariffNameRu:Эконом@tariffNameKr:Ekonom@tariffNameEn:Econom@tariffNameGr:ეკონომიკა@",
      "icon": "car_econom",
      "description": "TitleEn:Convenient fare@TariffInfoEn:Matiz, Spark@GrowthEn:The price can increase@...",
      "options": [
        {
          "id": 201,
          "name": "!",
          "value": 5000,
          "mandatory": false
        }
      ],
      "minCost": 10000,
      "cost": 12000,
      "costChangeAllowed": true,
      "costChangeStep": 1000,
      "costChangeStep2": null,
      "hint": null,
      "showEstimation": true,
      "Type": null,
      "minArriveTime": null
    }
  ]
}
```

## Tariff Response Fields

| Field | Type | Client usage |
| --- | --- | --- |
| `kind` | string | Decoded but not heavily used. |
| `serviceId` | string | Decoded but not heavily used. |
| `settings.cardPaymentAllowed` | bool | Decoded. Backend should use it to describe card availability, but current UI mainly derives card method from card list. |
| `settings.dispatcherCall.allow` | string | Decoded. |
| `settings.dispatcherCall.number` | string/null | Decoded. |
| `tariffs[].id` | int64 | Main tariff identifier. Sent as `tariff` in estimate and create-order requests. |
| `tariffs[].name` | string | Parsed for localized tariff name. |
| `tariffs[].icon` | string | Mapped to local car image. |
| `tariffs[].description` | string/null | Parsed for localized tariff details, bonus text, and price-increase explanation. |
| `tariffs[].options` | array | Source of option IDs. |
| `tariffs[].minCost` | double | Initial displayed price before estimate completes. Later overwritten by estimate `cost.amount`. |
| `tariffs[].cost` | double/null | Decoded but not central to display. |
| `tariffs[].costChangeAllowed` | bool | Initially from backend, later modified by estimate `cost.modifier`. |
| `tariffs[].costChangeStep` | double/null | Displayed in tariff details header when greater than zero. |
| `tariffs[].costChangeStep2` | double/null | Client-calculated price increase amount from estimate modifier; shown in tariff cards. |
| `tariffs[].hint` | string/null | Decoded. |
| `tariffs[].showEstimation` | bool | Controls loading shimmer. Set to `false` after estimate returns. |
| `tariffs[].Type` | string/null | Client mutates this to `add`, `multiply`, or `constant` after estimate. |
| `tariffs[].minArriveTime` | int/null | Client-calculated from nearby drivers response. |

## Localized Tariff Name Format

The app expects `tariffs[].name` to contain localized name fragments:

```text
tariffNameUz:Ekonom@
tariffNameRu:Эконом@
tariffNameKr:Ekonom@
tariffNameEn:Econom@
tariffNameGr:ეკონომიკა@
```

Example:

```text
tariffNameUz:Ekonom@tariffNameRu:Эконом@tariffNameKr:Ekonom@tariffNameEn:Econom@tariffNameGr:ეკონომიკა@
```

The app extracts the fragment based on `DataHolder.lang`:

- `uz` -> `tariffNameUz`
- `ru` -> `tariffNameRu`
- `en` -> `tariffNameEn`
- `kaa` -> `tariffNameKr`
- `ka` -> `tariffNameGr`

## Tariff Description Format

The app parses `tariffs[].description` as a delimited string with `@` separators.

Supported keys include:

```text
TitleUz:
TitleRu:
TitleEn:
TitleKr:
TitleGr:

TariffInfoUz:
TariffInfoRu:
TariffInfoEn:
TariffInfoKr:
TariffInfoGr:

GrowthUz:
GrowthRu:
GrowthEn:
GrowthKr:
GrowthGr:

Bonus_uz:
Bonus_ru:
Bonus_en:
Bonus_kr:
Bonus_gr:

BonusReturn_uz:
BonusReturn_ru:
BonusReturn_en:
BonusReturn_kr:
BonusReturn_gr:

TariffTitleDetails_uz:1
TariffDescriptionDetails_uz:1
TariffTitleDetails_ru:1
TariffDescriptionDetails_ru:1
TariffTitleDetails_en:1
TariffDescriptionDetails_en:1
TariffTitleDetails_kr:1
TariffDescriptionDetails_kr:1
TariffTitleDetails_gr:1
TariffDescriptionDetails_gr:1

increaseTitle_Uz:
increaseTitle_Ru:
increaseTitle_En:
increaseTitle_Kr:
increaseTitle_Gr:

increaseDesc_Uz:
increaseDesc_Ru:
increaseDesc_En:
increaseDesc_Kr:
increaseDesc_Gr:

increaseDialog_Uz:
increaseDialog_Ru:
increaseDialog_En:
increaseDialog_Kr:
increaseDialog_Gr:
```

The tariff details screen currently reads detail sections `1...2`, so backend should provide at least two `TariffTitleDetails_*` and `TariffDescriptionDetails_*` sections if this UI should be populated.

## Estimate Endpoint

Endpoint:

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

Important current behavior:

- Estimate payment method is always sent as `"cash"` because it uses `Constants.paymentType`, currently hardcoded to `"cash"`.
- Options include currently selected option IDs from shared state and the option mapped from `DataHolder.complainOptions`, if any.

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
    "calculation": "base + demand"
  },
  "distance": 3200
}
```

## Price Increase / Cost Modifier

The current app derives price-increase display mostly from the estimate response:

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

The client matches:

```text
estimate.cost.type == String(tariff.id)
```

Then it updates the tariff:

### No Modifier

If `modifier` is null:

```text
tariff.minCost = cost.amount
tariff.Type = "constant"
tariff.costChangeAllowed = false
tariff.costChangeStep2 = 0
tariff.showEstimation = false
```

### Add Modifier

If `modifier.type == "add"`:

```text
tariff.minCost = cost.amount
tariff.Type = "add"
tariff.costChangeStep2 = modifier.value
tariff.costChangeAllowed = true
tariff.showEstimation = false
```

Example:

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

Displayed fare: `15000`.

Displayed increase badge: `2000`.

### Multiply Modifier

If `modifier.type == "multiply"`:

```text
priceCost = cost.amount * modifier.value
tariff.minCost = priceCost
tariff.Type = "multiply"
tariff.costChangeStep2 = priceCost - cost.amount
tariff.costChangeAllowed = true
tariff.showEstimation = false
```

Example:

```json
{
  "cost": {
    "type": "1001",
    "amount": 15000,
    "modifier": {
      "type": "multiply",
      "value": 1.2
    },
    "calculation": "..."
  },
  "distance": 3200
}
```

Displayed fare: `18000`.

Displayed increase badge: `3000`.

### Other Modifier Types

Any other modifier type is treated as constant pricing:

```text
tariff.Type = "constant"
tariff.costChangeAllowed = false
tariff.costChangeStep2 = 0
```

## Price Increase Explanation Text

The tariff details dialog can show price-increase explanation text parsed from `tariffs[].description`:

```text
increaseTitle_En:Due to the high demand for taxis@
increaseDesc_En:The tariff has been temporarily increased@
increaseDialog_En:Due to high demand, there are not enough available cars near you...@
```

Backend should include localized `increaseTitle_*`, `increaseDesc_*`, and `increaseDialog_*` fragments when price increase messaging is needed.

## Nearby Drivers and Tariff Availability

Endpoint:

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

The app uses nearby drivers to calculate `minArriveTime`.

If driver list is empty:

```text
minArriveTime = -1
```

The order button is disabled for the selected tariff when:

```text
minArriveTime == nil || minArriveTime == -1
```

Backend should return an empty array when there are no available drivers for a tariff.

## Tariff Options

Tariff options are returned inside each tariff:

```json
{
  "id": 201,
  "name": "!",
  "value": 5000,
  "mandatory": false
}
```

Swift model:

```swift
struct TariffOption: Codable {
    var id: Int64
    var name: String
    var value: Double
    var mandatory: Bool
}
```

The app uses option `id` in estimate and order creation payloads:

```json
{
  "options": [201, 191000154796099]
}
```

## Option Name Mapping for UI

For display in the wishes/options sheet, the app maps the last character of `option.name`:

| Option `name` suffix | UI label key |
| --- | --- |
| `!` | `door_to_door` |
| `@` | `turn_on_air_conditioner` |
| `#` | `smoking_lounge` |
| `$` | `battery_charging` |
| `%` | `gas_should_be_given` |
| `^` | `with_usb_charger` |
| `&` | `car_with_luggage_needed` |
| `*` | `car_with_roof_luggage_needed` |
| `-` | `must_deliver_alcohol` |
| `/` | `extra_person` |

If `option.name` does not end with one of these characters, it is not shown in the wishes/options sheet.

## Numeric Option Mapping

There is also a separate option lookup using `DataHolder.complainOptions` values `1...5`.

When `DataHolder.complainOptions == 1`, the app searches the selected tariff options for:

```text
option.name == "1"
```

When `DataHolder.complainOptions == 2`, it searches for:

```text
option.name == "2"
```

And so on through `5`.

If found, that option ID is appended to estimate/order options.

Current note: the codebase does not currently show a clear place where `DataHolder.complainOptions` is set from the wishes UI, so backend should not assume these numeric options are always sent.

## Current Wishes/Options Sheet Behavior

The wishes sheet displays options from `DataHolder.listOptions`, which is populated from tariff options.

However, the current implementation keeps toggle changes in local sheet state and does not copy checked options back into `DataHolder.option` when the user taps save.

That means the visible option toggles may not currently affect the create-order payload.

Options that reliably affect order creation today:

- The numeric option selected through `DataHolder.complainOptions`, if any.
- The card payment option ID `191000154796099`, when payment method is card.

Backend should still support the general `options: [Int64]` array because that is the intended contract and may be fixed client-side later.

## Payment Options

The user-facing payment methods are:

```text
cash
credit_card
```

The create-order request includes both:

1. `paymentMethod.kind`
2. Payment-related option ID when card is selected

### Cash Order

For cash payment:

```json
{
  "paymentMethod": {
    "kind": "cash",
    "id": "191000000026125",
    "name": "Beznal",
    "enoughMoney": true
  },
  "options": []
}
```

The app removes option ID `191000154796099` from the options array.

### Card Order

For card payment:

```json
{
  "paymentMethod": {
    "kind": "credit_card",
    "id": "191000000026125",
    "name": "Beznal",
    "enoughMoney": true
  },
  "options": [191000154796099]
}
```

The app appends option ID:

```text
191000154796099
```

Backend should treat `paymentMethod.kind == "credit_card"` as the primary signal and use option `191000154796099` as a compatibility/legacy signal.

Backend should also validate that the authenticated user has a confirmed main card, because the app does not send `card_token` in the order payload.

## Create Order Use of Tariffs and Options

Endpoint:

```http
POST /api/client/mobile/4.0/orders
```

Relevant request fields:

```json
{
  "paymentMethod": {
    "kind": "credit_card",
    "id": "191000000026125",
    "name": "Beznal",
    "enoughMoney": true
  },
  "tariff": 1001,
  "options": [201, 191000154796099],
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
    "value": "2026-06-02 13:17"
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

## Backend Compatibility Checklist

- `POST /service` returns tariff IDs, localized tariff names, options, and service settings.
- Tariff `name` includes all expected `tariffName*` fragments.
- Tariff `description` includes localized details when the UI should show rich tariff info.
- Estimate `cost.type` should equal the tariff ID as a string.
- Estimate `cost.amount` should represent the base/current price expected by the app.
- Estimate `cost.modifier.type` should be `add`, `multiply`, or null/unsupported.
- For `add`, `modifier.value` is shown as the increase amount.
- For `multiply`, `modifier.value` is treated as a multiplier and the app displays `amount * value`.
- Nearby drivers endpoint returns an empty array when no drivers are available.
- Tariff options intended for display should use one of the known suffixes.
- Card payment should be accepted when `paymentMethod.kind == "credit_card"` and/or option `191000154796099` is present.
- Backend should deduplicate option IDs defensively.
- Backend should validate that option IDs are valid for the selected tariff.
- Backend should validate payment method/card state server-side and not rely only on the client option array.
