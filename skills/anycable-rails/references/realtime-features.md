# Building real-time features with AnyCable

Summary: start with signed streams and server-side broadcasts. Add a channel only when the client must call the server.
Use whispers for ephemeral client events and presence for "who is online".
Use reliable streams so that clients do not miss messages.

## 1. Signed streams or channels

| Need | Use |
|---|---|
| Server pushes updates to the page (Turbo Streams, JSON) | Signed stream: `turbo_stream_from` or `$pubsub` |
| Clients send ephemeral events to each other (typing, cursors) | Signed stream + whispers (§3) |
| Who is online | Signed stream + presence (§4) |
| The client calls server code over the socket (`perform`) | Channel |
| Per-subscription server logic: authorization that a signature cannot express, presence controlled by the server, custom stream selection | Channel |

Signed streams need no RPC. The server verifies the signature itself. A signed stream name is a capability: anyone with the name can subscribe until the secret changes. Render it only for users who may read the stream.

Docs: <https://docs.anycable.io/anycable-go/signed_streams>.

### Turbo Streams

No AnyCable-specific Ruby code is needed. Read `hotwire.md` for the JS setup, broadcasts to others and the presence element:

```erb
<%= turbo_stream_from @chat, :messages %>
```

```ruby
class Message < ApplicationRecord
  belongs_to :chat

  after_create_commit -> { broadcast_append_later_to chat, :messages }
end
```

Requirements: `config.turbo.signed_stream_verifier_key = AnyCable.config.secret` and turbo streams on the server (`[streams] turbo = true`).

### `$pubsub` streams (JSON, non-Turbo clients)

```ruby
# Render the signed name for the client
signed_stream_name([chat, :typing]) # view helper
AnyCable::Rails.signed_stream_name([chat, :typing]) # anywhere

# Broadcast to the same stream (anycable-rails turns arrays into stream names)
ActionCable.server.broadcast([chat, :typing], {event: "typing", user_id: user.id})
```

```js
import cable from "./cable"

const channel = cable.streamFromSigned(signedName)
channel.on("message", (msg) => { /* ... */ })
```

### Channels

Channels work as in Action Cable, with these AnyCable rules:

- A new channel object handles each command. Instance variables set in `subscribed` are gone in the next action. Use `state_attr_accessor`:

  ```ruby
  class ChatChannel < ApplicationCable::Channel
    state_attr_accessor :room

    def subscribed
      self.room = Room.find(params[:id])
      stream_for room
    end

    def speak(data)
      room.messages.create!(body: data["body"], user: current_user)
    end
  end
  ```

- No `periodically` timers. No `stream_from` with a block or a custom coder.
- Every command is an RPC call. Keep actions fast. Move slow work to jobs.

Docs: <https://docs.anycable.io/rails/channels_state>, <https://docs.anycable.io/rails/compatibility>.

## 2. Authentication

**JWT (recommended).** The token carries the connection identifiers. The server verifies it without RPC.

```erb
<%# app/views/layouts/application.html.erb %>
<%= action_cable_with_jwt_meta_tag(user: current_user) %>
```

- Keywords must match `identified_by`.
- AnyCable does not call `Connection#connect` with JWT.
- Tokens expire (`jwt_ttl`, 1 hour by default). The server then disconnects the client with `token_expired`. Add a refresher, so that long-lived pages reconnect:

  ```js
  import { createCable, fetchTokenFromHTML } from "@anycable/web"

  // Loads the current page in the background and reads the new meta tag
  export default createCable({
    protocol: "actioncable-v1-ext-json",
    tokenRefresher: fetchTokenFromHTML()
  })
  ```

  `fetchTokenFromHTML` sends the `X-ANYCABLE-OPERATION: token-refresh` header. Return a minimal page with the meta tag for that header to save server time.
- Manual tokens (mobile clients, an API): `AnyCable::JWT.encode({user: user}, expires_at: 10.minutes.from_now)`.
- Keep the token out of URLs and logs: `createCable({websocketAuthStrategy: "sub-protocol"})` with `anycable_token_meta_tag`. Needs AnyCable server 1.6+.

**Cookies (RPC).** The server forwards the cookies to Rails. `connect` runs as in Action Cable. Every connection costs an RPC call. The WebSocket host must share the cookie domain.

Docs: <https://docs.anycable.io/rails/authentication>, <https://github.com/anycable/anycable-client#token-based-authentication>.

## 3. Whispers

A whisper is a client-to-client message. It goes through the AnyCable server to the other subscribers of the stream. Rails does not see it.

Use whispers for state that may be lost: typing indicators, cursor positions, "user is viewing". Do not use them for data that must be saved or trusted. Any subscriber can whisper any payload.

Signed streams: turn on whispers on the server (`[streams] whisper = true` or `ANYCABLE_STREAMS_WHISPER=true`).

```js
const channel = cable.streamFromSigned(signedName)

channel.whisper({ event: "typing", name: currentUserName })

channel.on("message", (msg) => {
  if (msg.event === "typing") showTyping(msg.name)
})
```

Channels: declare the whisper stream. Only one whisper stream per subscription:

```ruby
class ChatChannel < ApplicationCable::Channel
  def subscribed
    stream_for room, whisper: true
  end
end
```

- The sender does not get its own whisper (AnyCable server). The Action Cable server sends it back to the sender too.
- Throttle frequent events (for example, cursor moves to 10–20 per second).

Docs: <https://docs.anycable.io/rails/extensions#whispering>.

## 4. Presence

Presence keeps the set of users that are online on a stream. It needs the broker and the extended protocol.

- Signed streams: the client joins with `channel.presence.join(id, info)`.
- Channels: the server joins with `join_presence`.
- Hotwire: the `<turbo-cable-presence-source>` element.
- Rails code reads the set with the REST API.

Read `presence.md` before you build a presence feature.

## 5. Broadcasting

**Broadcast from jobs, not from the request.** Use `broadcast_*_later_to` or a job when the broadcast renders a partial. The request stays fast.

**Batch broadcasts.** Messages in one batch go in one request and keep their order.

```ruby
AnyCable.broadcast_adapter.batching do
  Turbo::StreamsChannel.broadcast_remove_to(list, target: card)
  Turbo::StreamsChannel.broadcast_append_to(other_list, target: "cards", partial: "cards/card", locals: {card: card})
end
```

Or batch every request and job automatically: `batch_broadcasts: true` (`ANYCABLE_BATCH_BROADCASTS=true`).

**Broadcast to others.** Skip the client that made the change (it already has the update from the HTTP response):

1. The client sends its socket id with requests. Turbo: `start(cable, { requestSocketIDHeader: true })`. Other `fetch` calls: add `X-Socket-ID: cable.sessionId`. Turbo details and the `_later_` caveat: `hotwire.md` §5.
2. Rails stores the header for the request. Active Job carries it into jobs.
3. Broadcast with the option:

   ```ruby
   ActionCable.server.broadcast(stream, payload, to_others: true)
   ChatChannel.broadcast_to(room, payload, to_others: true)

   AnyCable::Rails.broadcasting_to_others do
     Turbo::StreamsChannel.broadcast_replace_to(card.board, target: card, partial: "cards/card", locals: {card: card})
   end
   ```

Docs: <https://docs.anycable.io/rails/extensions#broadcast-api>, <https://docs.anycable.io/ruby/broadcast_adapters>.

**Turbo page refreshes.** `broadcasts_refreshes` and `broadcast_refresh_later_to` send a "reload" signal. Each client then requests the page again. That is simple and handles personalization, but each broadcast causes one request per open page. Use it for low-traffic pages. Debounce bulk updates.

## 6. Reliable streams and the page-load gap

Action Cable delivers each message at most once. Messages are lost:

- during a reconnect;
- between the page render and the subscription ("late to the party").

AnyCable reliable streams fix both:

1. Server: the broker (`presets = ["broker"]`). Several server nodes need a shared broker (AnyCable Pro) and `pubsub`.
2. Rails: the `http` or `redisx` broadcast adapter. The legacy `redis` adapter does not work.
3. Client: `createCable({ protocol: "actioncable-v1-ext-json" })`.
4. Layout: ask for the history since the page render:

   ```erb
   <meta name="action-cable-history-timestamp" content="<%= Time.now.to_i %>">
   ```

Then:

- Updates must be idempotent. A message can arrive twice. `replace` and `update` with stable DOM ids are safe. `append` can duplicate items: give appended elements a DOM id, and Turbo replaces an existing element with the same id.
- History is limited (100 messages and 5 minutes by default). Handle the loss:

  ```js
  channel.on("info", (ev) => {
    if (ev.type === "history_not_found") Turbo.visit(window.location.href, { action: "replace" })
  })
  ```

- A restored session does not call `subscribed` or `disconnect` again.

Docs: <https://docs.anycable.io/anycable-go/reliable_streams>.

## 7. Stream design

- Name streams after the resource, not the user: `[chat, :messages]`, not `[user, :chat_messages]`.
- Per-user streams are fine for truly personal data: notifications, a job's progress for its initiator.
- For one-off progress (an import, an LLM answer), use a stream per operation: `turbo_stream_from [import, :progress]`.
- Do not stream unescaped user content with `html:`. Render a partial or escape the content.
- Personalization: read `personalization.md` before you render user-specific HTML in a broadcast.
