# Hotwire and Turbo Streams with AnyCable

Summary: Turbo Streams work with AnyCable without RPC. Use `@anycable/turbo-stream` instead of `@hotwired/turbo-rails` on the client.
Sign streams with the AnyCable secret. Broadcast from jobs. Use broadcasts to others and the presence element when the feature needs them.

Docs: <https://docs.anycable.io/guides/hotwire>. Package: <https://github.com/anycable/anycable-client/tree/master/packages/turbo-stream>.

## 1. How it works

```text
turbo_stream_from  →  <turbo-cable-stream-source signed-stream-name="...">
                                   │  subscribe (Turbo::StreamsChannel)
                                   ▼
Rails  ── broadcast ──▶  AnyCable server  ── message ──▶  Turbo renders <turbo-stream>
```

- The AnyCable server verifies the signed stream name itself. Rails is not called.
- The view helpers and the model broadcasts of `turbo-rails` do not change.
- Only the JS side changes: `@anycable/turbo-stream` registers the `<turbo-cable-stream-source>` element with the AnyCable client.

## 2. Server and Rails setup

The generator does all of this for Hotwire apps (`installation.md` §2). Check each item:

1. Rails signs Turbo streams with the AnyCable secret: `config.turbo.signed_stream_verifier_key = AnyCable.config.secret` in `config/application.rb`.
2. The server accepts Turbo streams: `[streams] turbo = true` in `anycable.toml`, or `ANYCABLE_TURBO_STREAMS=true`.
3. The server has the same secret: `ANYCABLE_SECRET`.
4. Apps without custom channels run without RPC: `--rpc=none` (`installation.md` §1). Use JWT for authentication (`installation.md` §4).

A `turbo_stream_from` with a custom `channel:` option needs RPC. Only `Turbo::StreamsChannel` works without RPC.

## 3. JS packages

Install the packages:

| Bundler | Command |
|---|---|
| Importmap | `bin/importmap pin @hotwired/turbo @anycable/web @anycable/turbo-stream` |
| Yarn | `yarn add @anycable/web @anycable/turbo-stream` |
| npm | `npm install @anycable/web @anycable/turbo-stream` |

Remove `@hotwired/turbo-rails` from the JS (the Ruby gem `turbo-rails` stays). Pin or install `@hotwired/turbo` instead.

Warning: `@hotwired/turbo-rails` also puts the HTTP method of `data-turbo-method` links into a `_method` form param (`fetch_requests.js`). Without it, Turbo sends a real `DELETE` (or `PATCH`, `PUT`). A `302` redirect after it is followed with the same method, and the request fails. Before the switch:

1. Find the links and forms with `turbo_method` or `data-turbo-method` (for example, sign-out).
2. Make sure that their actions redirect with `status: :see_other`.

Fix the controllers. Do not copy the `turbo-rails` code into `vendor/` or `app/javascript`.

Create one cable module:

```js
// app/javascript/cable.js
import { createCable } from "@anycable/web"

export default createCable({ protocol: "actioncable-v1-ext-json" })
```

Start the Turbo integration in the entry point:

```js
// app/javascript/application.js
import "@hotwired/turbo"
import { start } from "@anycable/turbo-stream"
import cable from "./cable"

start(cable, { delayedUnsubscribe: true, requestSocketIDHeader: true })
```

`start` options (source: `packages/turbo-stream/start.js`):

| Option | Default | Meaning |
|---|---|---|
| `delayedUnsubscribe` | `0` (`true` = 300 ms) | Keep the subscription for this time after the element leaves the page. Turbo navigation and morphing then do not cause unsubscribe/subscribe cycles. Turn it on. |
| `requestSocketIDHeader` | off | Add `X-Socket-ID: <cable.sessionId>` to Turbo requests. Needed for broadcasts to others (§5). A string sets a custom header name. |
| `presence` | `false` | Register `<turbo-cable-presence-source>` (§7). |
| `channelClass` | `TurboChannel` | A custom JS channel class, for example to log or filter actions. |
| `tagName` | `turbo-cable-stream-source` | A custom tag for stream sources. Needs a custom Rails helper. |
| `presenceTagName` | `turbo-cable-presence-source` | A custom tag for the presence element. |

Rules:

- Do not import `@hotwired/turbo-rails` anywhere. It registers `<turbo-cable-stream-source>` first and opens its own Action Cable connection. Search the JS, including the JS of gems and Stimulus controllers.
- Import the cable from one module. A second `createCable` call opens a second connection.
- `@anycable/turbo-stream` does not subscribe elements on Turbo cache previews. That saves subscriptions during navigation.

## 4. Streams

```erb
<%# Subscribe the page %>
<%= turbo_stream_from @chat, :messages %>
```

```ruby
class Message < ApplicationRecord
  belongs_to :chat

  # Render and broadcast in a job, not in the request
  after_create_commit -> { broadcast_append_later_to chat, :messages }
  after_update_commit -> { broadcast_replace_later_to chat, :messages }
  after_destroy_commit -> { broadcast_remove_to chat, :messages }
end
```

- A signed stream name is a capability. Anyone with the name can subscribe. Render `turbo_stream_from` only for users who may read the stream.
- Name streams after the resource: `[chat, :messages]`. See `realtime-features.md` §7.
- Give every broadcast element a stable DOM id (`dom_id`). Then a message that arrives twice does no harm (§6).
- A broadcast partial has no `current_user`. Read `personalization.md` before you put viewer-specific HTML in it.

## 5. Broadcasting

### Batches

Broadcasts of one change must arrive in order. Send them in one batch:

```ruby
AnyCable.broadcast_adapter.batching do
  card.broadcast_remove_to(old_list)
  card.broadcast_append_to(new_list, target: "cards")
end
```

Or batch every request and job: `batch_broadcasts: true` (`ANYCABLE_BATCH_BROADCASTS=true`).

### Broadcasts to others

Skip the browser tab that made the change. That tab already has the update from the HTTP response.

1. The client sends its socket id: `start(cable, { requestSocketIDHeader: true })`.
2. Rails reads the `X-Socket-ID` header for each controller action. Jobs enqueued in that action keep the socket id. Source: `lib/anycable/rails/socket_id_tracking.rb`.
3. Wrap the broadcast:

   ```ruby
   def update
     @card.update!(card_params)

     AnyCable::Rails.broadcasting_to_others do
       @card.broadcast_replace_to(@card.board)
     end

     respond_to do |format|
       format.turbo_stream
       format.html { redirect_to @card.board }
     end
   end
   ```

Warning: `broadcasting_to_others` affects only the broadcasts in the block. A `broadcast_*_later_to` call in the block enqueues a job. The job keeps the socket id, but not the "to others" option. The job broadcasts to all clients. Source: `lib/anycable/rails.rb` (`with_broadcast_options` is thread-local) and `lib/action_cable/subscription_adapter/any_cable.rb`.

Use one of these instead:

- a synchronous `broadcast_*_to` in the block (as in the example);
- your own job that wraps the broadcast in `AnyCable::Rails.broadcasting_to_others`;
- `ActionCable.server.broadcast(stream, html, to_others: true)` with HTML that you render yourself.

### Page refreshes

`broadcasts_refreshes` and `broadcast_refresh_later_to` send a refresh signal. Each client then loads the page again with its own `current_user`. Turbo ignores a refresh that comes from the same request.

- Good for pages with few viewers and rare updates.
- Bad for busy pages: each broadcast causes one request from every open page.

## 6. Reliable streams

Turbo Streams lose messages during reconnects and between the page render and the subscription. AnyCable reliable streams fix that:

1. The server runs the broker: `presets = ["broker"]`.
2. Rails uses the `http` or `redisx` broadcast adapter.
3. The cable uses `protocol: "actioncable-v1-ext-json"`.
4. The layout requests the history since the render:

   ```erb
   <meta name="action-cable-history-timestamp" content="<%= Time.now.to_i %>">
   ```

Updates must be idempotent. `replace`, `update` and `remove` with stable DOM ids are safe. For `append` and `prepend`, Turbo replaces an existing element with the same id.

Details: `realtime-features.md` §6.

## 7. Presence element

`<turbo-cable-presence-source>` shows who is on the page with no custom JS. Requirements:

- `@anycable/turbo-stream` 0.8.0 or later, and `start(cable, { presence: true })`;
- the broker on the server (`presets = ["broker"]`);
- the extended protocol (`actioncable-v1-ext-json`).

It works without RPC. Read `presence.md` for presence in general.

```erb
<turbo-cable-presence-source
  signed-stream-name="<%= Turbo::StreamsChannel.signed_stream_name([@document, :presence]) %>"
  presence-id="<%= dom_id(current_user, :presence) %>"
  ignore-self>
  <p>Viewers: <span data-presence-counter>0</span></p>
  <div id="viewers"></div>

  <template>
    <%= turbo_stream.append "viewers" do %>
      <div id="<%= dom_id(current_user, :presence) %>"><%= current_user.name %></div>
    <% end %>
  </template>
</turbo-cable-presence-source>
```

How it works (source: `packages/turbo-stream/presence_source_element.js`):

1. On connect, the element joins presence with `presence-id`. The presence info is the HTML of the `<template>`.
2. It reads the current presence set and runs the join HTML of every present user.
3. On `join`, it runs the new user's HTML as a Turbo Stream action.
4. On `leave`, it removes the element whose `id` equals the presence id. Use the same value for `presence-id` and for the DOM id in the template.

| Attribute | Set by | Meaning |
|---|---|---|
| `signed-stream-name` | you | The stream. Sign it with `Turbo::StreamsChannel.signed_stream_name`. |
| `presence-id` | you | Required. One id per user. Several tabs with the same id count as one user. |
| `ignore-self` | you | Do not show the current user and do not count them. |
| `connected` | element | The subscription is active. |
| `present` | element | At least one user is present. Use it in CSS, for example `[present] .empty { display: none }`. |

- `[data-presence-counter]` inside the element shows the number of users.
- Each user renders their own template. No personalized broadcast is needed.

Warning: the template HTML comes from the client. Any holder of the signed stream name can send any HTML to the other viewers. Render the element only for trusted, signed-in users. Keep a strict Content Security Policy.

Article: <https://evilmartians.com/chronicles/simple-declarative-presence-for-hotwire-apps-with-anycable>. Example: <https://github.com/anycable/anycasts_demo/pull/17>.

## 8. Custom channel classes and tags

A custom JS channel class can intercept Turbo Stream actions:

```js
import { start, TurboChannel } from "@anycable/turbo-stream"
import cable from "./cable"

class LogChannel extends TurboChannel {
  receive(message) {
    console.debug("turbo action", message)
    super.receive(message)
  }
}

start(cable, { channelClass: LogChannel, delayedUnsubscribe: true })
```

A custom tag (`tagName`) needs a Rails helper that renders it. See the package README.

## 9. Turbo Streams over SSE

Pages that only receive updates can use Server-Sent Events. No JS client is needed:

```erb
<turbo-stream-source src="<%= "https://ws.example.com/events?turbo_signed_stream_name=#{Turbo::StreamsChannel.signed_stream_name(@chat)}" %>"></turbo-stream-source>
```

SSE reconnects with `Last-Event-ID`. Turn on reliable streams to get the missed messages. Docs: <https://docs.anycable.io/anycable-go/sse>.

## 10. Checks

- DevTools → Network → WS: one connection to the AnyCable host.
- `turbo-cable-stream-source[connected]` is on the page after the subscription. Use it in system tests (`testing.md`).
- A broadcast from the console arrives:

  ```sh
  bin/rails runner 'Turbo::StreamsChannel.broadcast_append_to(Chat.first, :messages, target: "messages", html: "<p>ping</p>"); AnyCable.broadcast_adapter.shutdown'
  ```

- A scripted check of one signed stream: `live-checks.md`.
