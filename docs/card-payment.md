# Geo Go Card Payment

This document describes the current iOS client flow for adding, confirming, listing, and selecting payment cards.

## Overview

Card operations use the Atmos payment API base URL:

```text
https://payment.uz.taxi/api/v1/atmos/
```

Current card endpoints:

- `POST /card/init`
- `POST /card/confirm`
- `GET /card/user/{userId}`
- `PUT /card/{cardId}`

The app does not currently implement card deletion.

## User Identifier

Card endpoints use `userId`, which is the user phone number without a leading `+`.

Example:

```text
+998901234567 -> 998901234567
```

If the stored phone has no leading `+`, the app sends it unchanged.

## Authentication and Headers

The current iOS implementation does not send HMAC headers or bearer tokens to the Atmos card endpoints.

`NetworkService` always sends:

```http
Content-Type: application/json
```

No `Hive-Profile`, `Date`, `Authentication`, or `X-Hive-GPS-Position` headers are sent for card endpoints.

## Add Card Flow

Adding a card is a two-step flow:

1. Initialize card binding with card number, expiry, and user ID.
2. Confirm card binding with OTP, transaction ID, user ID, card name, and temporary card ID.

### UI Validation Before Init

The app enables the first “send” button only when:

- `cardName` is not empty.
- `cardNumber` has exactly 16 digits.
- `expiryDate` has exactly 4 digits.

The expiry field is entered as:

```text
MMYY
```

Before sending, the app converts it to:

```text
YYMM
```

Example:

```text
Input: 1228
Sent: 2812
```

## Initialize Card

```http
POST https://payment.uz.taxi/api/v1/atmos/card/init
```

Request:

```json
{
  "card_number": "8600123412341234",
  "expiry": "2812",
  "userId": "998901234567"
}
```

Swift request model:

```swift
struct ModelAddCard: Codable {
    let card_number: String
    let expiry: String
    let userId: String
}
```

Expected response:

```json
{
  "success": true,
  "error": null,
  "phone": "+998901234567",
  "result": {
    "code": "OK",
    "description": "OTP sent"
  },
  "transaction_id": 123456,
  "id": 42
}
```

Swift response model:

```swift
struct ModelAddCardResponse: Codable {
    let success: Bool
    let error: String?
    let phone: String?
    let result: AddCardResult?
    let transaction_id: Int?
    let id: Int?
}

struct AddCardResult: Codable {
    let code: String
    let description: String
}
```

Client behavior:

- If `success == true`, the UI switches to OTP entry mode.
- If `success == false`, the app shows `error`.
- The app force unwraps `transaction_id` and `id` during confirmation, so both should be present on success.

## Confirm Card

After initialization succeeds, the user enters a 6-digit OTP.

### UI Validation Before Confirm

The app enables the confirm button only when:

```text
otpCode.count == 6
```

### Confirm Endpoint

```http
POST https://payment.uz.taxi/api/v1/atmos/card/confirm
```

Request:

```json
{
  "otp": "123456",
  "transaction_id": 123456,
  "userId": "998901234567",
  "card_name": "My Visa",
  "id": "42"
}
```

Swift request model:

```swift
struct ModelConfirmCard: Codable {
    let otp: String
    let transaction_id: Int
    let userId: String
    let card_name: String
    let id: String
}
```

Expected response:

```json
{
  "success": true,
  "status": "success",
  "error": null,
  "data": {
    "card_expiry": "12/28",
    "card_holder": "CARD HOLDER",
    "card_number": "860012******1234",
    "card_name": "My Visa",
    "card_pan": "860012******1234",
    "card_token": "token_abc",
    "createdAt": "2026-06-02T10:00:00.000Z",
    "is_main": true,
    "id": 42,
    "updatedAt": "2026-06-02T10:00:00.000Z",
    "userId": 998901234567,
    "confirmed": true
  }
}
```

Swift response model:

```swift
struct ModelConfirmCardResponse: Codable {
    let data: DataX?
    let status: String?
    let success: Bool
    let error: String?
}
```

Client behavior:

- If `success == true`, the add-card screen closes.
- If `success == false`, the app shows `error`.

## List User Cards

The payment screen loads cards on appear.

```http
GET https://payment.uz.taxi/api/v1/atmos/card/user/{userId}
```

Example:

```http
GET https://payment.uz.taxi/api/v1/atmos/card/user/998901234567
```

Expected response:

```json
{
  "success": true,
  "status": "success",
  "error": null,
  "data": [
    {
      "card_expiry": "12/28",
      "card_holder": "CARD HOLDER",
      "card_id": "provider-card-id",
      "card_pan": "860012******1234",
      "card_token": "token_abc",
      "createdAt": "2026-06-02T10:00:00.000Z",
      "id": 42,
      "is_main": true,
      "updatedAt": "2026-06-02T10:00:00.000Z",
      "userId": 998901234567,
      "card_name": "My Visa",
      "confirmed": true
    }
  ]
}
```

Swift response model:

```swift
struct ModelGetCards: Codable {
    let data: [CardData]?
    let status: String?
    let success: Bool
    let error: String?
}
```

Card fields expected by the app:

| JSON field | Type | Used for |
| --- | --- | --- |
| `card_expiry` | string | Displayed as expiry date. |
| `card_holder` | string | Decoded but not displayed. |
| `card_id` | string/null | Decoded but not displayed. |
| `card_pan` | string | Displayed masked PAN and stored as selected card text. |
| `card_token` | string | Decoded but not currently sent in order creation. |
| `createdAt` | string | Decoded only. |
| `id` | int | Used when setting a card as main. |
| `is_main` | bool | Controls selected card/payment method. |
| `updatedAt` | string | Decoded only. |
| `userId` | int | Decoded only. |
| `card_name` | string | Displayed as card title. |
| `confirmed` | bool | Decoded only. |

Client behavior:

- If no cards are returned, payment method becomes `cash`.
- If any card has `is_main == true`, payment method becomes `credit_card`.
- The app stores the main card `card_pan` in `UserDefaults` for display.
- The payment list displays all returned cards, regardless of `confirmed`; backend should avoid returning unconfirmed cards unless they should be visible.

## Set Card as Main

When the user taps a card radio button, the app marks it as the main card.

```http
PUT https://payment.uz.taxi/api/v1/atmos/card/{cardId}
```

Request:

```json
{
  "is_main": true,
  "userId": "998901234567"
}
```

Swift request model:

```swift
struct ModelUpdateCardAsMain: Codable {
    let is_main: Bool
    let userId: String
}
```

Expected response uses the same shape as confirm:

```json
{
  "success": true,
  "status": "success",
  "error": null,
  "data": {
    "card_expiry": "12/28",
    "card_holder": "CARD HOLDER",
    "card_number": "860012******1234",
    "card_name": "My Visa",
    "card_pan": "860012******1234",
    "card_token": "token_abc",
    "createdAt": "2026-06-02T10:00:00.000Z",
    "is_main": true,
    "id": 42,
    "updatedAt": "2026-06-02T10:00:00.000Z",
    "userId": 998901234567,
    "confirmed": true
  }
}
```

Client behavior:

- If `success == true`, the app reloads the card list.
- If `success == false`, the app shows `error`.
- Backend should ensure only one card per user is `is_main == true`.

## Cash vs Card Payment Selection

The app stores payment method locally as:

```text
cash
credit_card
```

Payment selection is derived from the card list:

- If there are no cards, method is `cash`.
- If no returned card has `is_main == true`, method is `cash`.
- If any returned card has `is_main == true`, method is `credit_card`.

The app does not currently send a selected `card_token` or card database ID in the order creation request. Instead, it sets:

```json
{
  "paymentMethod": {
    "kind": "credit_card",
    "id": "191000000026125",
    "name": "Beznal",
    "enoughMoney": true
  }
}
```

Backend should resolve the actual payment card from the authenticated user and the user’s main card record.

## Card Option in Order Creation

When order creation payload is built:

- If payment method is `cash`, option ID `191000154796099` is removed.
- If payment method is `credit_card`, option ID `191000154796099` is appended.

Relevant create-order fields:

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

Backend should not rely only on the option ID to detect card payment; it should also check `paymentMethod.kind`.

## Known Current Client Quirks

- The app does not send auth headers to Atmos card endpoints.
- The app does not send `card_token` in order creation.
- The app force unwraps `transaction_id` and `id` from successful card init responses.
- The app lists all returned cards and does not filter by `confirmed`.
- The UI has a “cash” row, but the current handler does not send `is_main: false`; it calls the main-card update endpoint with `is_main: true` for the existing main card. Backend/API behavior should not depend on the client being able to unset the main card today.
- Duplicate option IDs are possible in order creation because selected options are kept in shared state.

## Backend Compatibility Checklist

- `POST /card/init` accepts `card_number`, `expiry` in `YYMM`, and `userId`.
- Successful init returns `success: true`, `transaction_id`, and `id`.
- Failed init returns `success: false` and a user-readable `error`.
- `POST /card/confirm` accepts a 6-digit `otp`, `transaction_id`, `userId`, `card_name`, and string `id`.
- Successful confirm returns `success: true` and card data.
- `GET /card/user/{userId}` returns `data` as an array, even if empty.
- Card list fields match snake_case names expected by the app.
- Only confirmed cards intended for payment should be returned.
- Exactly one card should be `is_main == true` when the user has selected card payment.
- `PUT /card/{cardId}` accepts `is_main: true` and makes that card the only main card for the user.
- Order creation can resolve card payment from `paymentMethod.kind == "credit_card"` plus the user’s main card.
