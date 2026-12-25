# Chat

This document describes the updated order chat integration for the iOS app.

The new chat service is order-based. A user joins the chat room for an active order, loads message history through REST, and exchanges new messages through Socket.IO.

## Service URLs

```text
Base URL: https://chat.uz.taxi
Socket.IO endpoint: wss://chat.uz.taxi/socket.io/
```

iOS connects with Socket.IO using websocket transport:

```swift
SocketManager(
    socketURL: URL(string: "https://chat.uz.taxi")!,
    config: [
        .log(false),
        .compress,
        .forceWebsockets(true),
        .reconnects(true)
    ]
)
```

## Required Data

Before opening chat, the app needs:

```text
orderId
chat JWT token
```

The token is required by the `join_order_chat` socket event. The backend should provide a real chat JWT for the current user and order.

Important backend-only secret:

```text
CHAT_JWT_SECRET
```

This is the server-side secret used to sign or verify chat JWTs. It must stay only in the backend environment configuration. Do not put this value in the iOS app, Android app, web frontend, or any public repository. The client should only receive the already-signed JWT token from the backend.

Current iOS integration note:

- `Geo Go/Ride/OrderChat.swift` keeps the chat connected from the moment an order has a driver until it ends.
- The token comes from `OrderChatToken.forOrder` in `Geo Go/Ride/OrderChatToken.swift`. The login key is never sent as a token.
- The backend has no address that hands out chat tokens yet. Until it has one, a build can join only if the computer that makes it has a file `Geo Go/Ride/Secrets.plist` with the chat key under `OrderChatKey`. Git ignores that file. A build made with it carries the key, against the rule above, so it is a stopgap. Android does the same today.
- Without that file the chat opens, but says that it is not connected and keeps the text.

Example JWT payload from the API document:

```json
{
  "sub": "driver-123",
  "role": "driver",
  "orderIds": ["order-456"]
}
```

For passenger app usage, backend should confirm the matching passenger/client role and token payload.

## Socket Flow

### 1. Connect

Client connects to:

```text
https://chat.uz.taxi
```

After socket connection, the app joins the active order chat.

### 2. Join Order Chat

Client emits:

```text
join_order_chat
```

Payload:

```json
{
  "orderId": "order-456",
  "token": "JWT_TOKEN"
}
```

Expected ack:

```json
{
  "ok": true
}
```

Error ack:

```json
{
  "ok": false,
  "error": "Order access denied"
}
```

iOS behavior:

- If join succeeds, the app fetches message history.
- If join fails, `connectionError` is updated with the backend error.

### 3. Load Message History

Client calls:

```text
GET https://chat.uz.taxi/api/orders/:orderId/messages?limit=100
```

Pagination:

```text
GET https://chat.uz.taxi/api/orders/:orderId/messages?limit=100&before=...
```

Expected response:

```json
{
  "messages": [
    {
      "id": "uuid",
      "roomId": "room-id",
      "orderId": "order-456",
      "senderType": "client",
      "senderId": "client-123",
      "messageType": "text",
      "text": "Yetib keldim",
      "mediaUrl": null,
      "mimeType": null,
      "durationSeconds": null,
      "createdAt": "2026-06-05T10:00:00.000Z",
      "deliveredAt": null,
      "readAt": null
    }
  ]
}
```

iOS maps each API message into the local `MessageObject` model. Incoming unread messages are immediately marked delivered and read while the chat screen is open.

### 4. Send Text Message

Client emits:

```text
send_message
```

Payload:

```json
{
  "orderId": "order-456",
  "type": "text",
  "text": "Yetib keldim",
  "targetLang": "uz"
}
```

Expected ack:

```json
{
  "ok": true,
  "message": {
    "id": "uuid",
    "roomId": "room-id",
    "orderId": "order-456",
    "senderType": "client",
    "senderId": "client-123",
    "messageType": "text",
    "text": "Yetib keldim",
    "mediaUrl": null,
    "mimeType": null,
    "durationSeconds": null,
    "createdAt": "2026-06-05T10:00:00.000Z",
    "deliveredAt": null,
    "readAt": null
  }
}
```

Current iOS behavior:

- Empty messages are ignored.
- The app sends `targetLang` from `DataHolder.lang`.
- The returned message is inserted or updated locally by `id`.

### 5. Receive New Message

Client listens for:

```text
message_created
```

Payload is the message object:

```json
{
  "id": "uuid",
  "roomId": "room-id",
  "orderId": "order-456",
  "senderType": "driver",
  "senderId": "driver-123",
  "messageType": "text",
  "text": "Men yetib keldim",
  "mediaUrl": null,
  "mimeType": null,
  "durationSeconds": null,
  "createdAt": "2026-06-05T10:01:00.000Z",
  "deliveredAt": null,
  "readAt": null
}
```

iOS behavior:

- Insert or update the message by `id`.
- If the message is not from `client`, emit delivered and read events.

### 6. Translation Event

Client listens for:

```text
message_translated
```

Payload:

```json
{
  "messageId": "uuid",
  "sourceLang": "uz",
  "targetLang": "en",
  "translatedText": "I have arrived",
  "provider": "provider-name"
}
```

iOS stores the translated text on the matching local message.

### 7. Delivery And Read Receipts

Client listens for:

```text
message_delivered
message_read
```

Delivered payload:

```json
{
  "id": "uuid",
  "deliveredAt": "2026-06-05T10:01:02.000Z"
}
```

Read payload:

```json
{
  "id": "uuid",
  "readAt": "2026-06-05T10:01:05.000Z"
}
```

Client also emits receipt events for incoming messages:

```text
message_delivered
message_read
```

Payload:

```json
{
  "orderId": "order-456",
  "messageId": "uuid"
}
```

Expected ack:

```json
{
  "ok": true
}
```

### 8. Typing Events

Client listens for:

```text
typing_started
typing_stopped
```

Payload:

```json
{
  "orderId": "order-456",
  "actor": "client"
}
```

iOS ignores typing events from `client` and treats other actors as the other participant typing.

The app can emit:

```text
typing_started
typing_stopped
```

Payload:

```json
{
  "orderId": "order-456"
}
```

## Media Messages

The chat API supports media upload, but the current iOS chat UI does not yet expose image or audio sending controls.

Upload endpoint:

```text
POST https://chat.uz.taxi/api/orders/:orderId/media
```

Request:

```text
multipart/form-data
field name: file
```

Allowed MIME types:

```text
image/jpeg
image/png
image/webp
audio/webm
audio/mpeg
audio/ogg
audio/mp4
```

Response:

```json
{
  "mediaUrl": "https://chat.uz.taxi/uploads/file.jpg",
  "mimeType": "image/jpeg"
}
```

After upload, client emits `send_message`.

Image payload:

```json
{
  "orderId": "order-456",
  "type": "image",
  "mediaUrl": "https://chat.uz.taxi/uploads/file.jpg",
  "mimeType": "image/jpeg"
}
```

Audio payload:

```json
{
  "orderId": "order-456",
  "type": "audio",
  "mediaUrl": "https://chat.uz.taxi/uploads/audio.ogg",
  "mimeType": "audio/ogg",
  "durationSeconds": 12
}
```

## Local iOS Model

The app maps backend messages into:

```json
{
  "creatorId": "client-123",
  "message": "Yetib keldim",
  "messageId": "uuid",
  "chatDate": "2026-06-05T10:00:00.000Z",
  "isMe": true,
  "isRead": false,
  "isDelete": false,
  "messageType": "text",
  "mediaUrl": null,
  "mimeType": null,
  "durationSeconds": null,
  "translatedText": null,
  "deliveredAt": null,
  "readAt": null
}
```

UI rules:

- `senderType == "client"` maps to `isMe == true`.
- `messageType == "text"` displays `text`.
- `readAt != nil` maps to `isRead == true`.
- Messages are sorted by `createdAt`.

## Current iOS Implementation Status

Implemented:

- Socket connection to `https://chat.uz.taxi`
- `join_order_chat`
- REST message history loading
- Text `send_message`
- `message_created`
- `message_translated`
- `message_delivered`
- `message_read`
- `typing_started`
- `typing_stopped`
- Delivered/read acknowledgements for incoming messages

Not yet implemented in UI:

- Media file picker
- Audio recording
- REST media upload
- Rendering image/audio message bubbles

## Minimal Web Flow

For a web implementation, use this sequence:

```text
get active orderId
get chat JWT token from backend
connect Socket.IO to https://chat.uz.taxi
emit join_order_chat with orderId and token
on successful ack, fetch GET /api/orders/:orderId/messages
render message history
listen for message_created and receipt/translation/typing events
emit send_message for text
upload media first, then emit send_message with type image or audio
emit message_delivered and message_read for incoming messages
disconnect when the chat screen closes
```

## Backend Questions To Confirm

- What exact JWT payload should passenger/client app receive?
- Does `GET /api/orders/:orderId/messages` require an auth header, or is socket join enough?
- Should `typing_started` and `typing_stopped` include the token, actor, or only `orderId`?
- Are `message_delivered` and `message_read` event payload fields always `id`, or can they return `messageId`?
