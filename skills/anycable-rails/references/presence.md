# Presence tracking

Summary: AnyCable presence keeps the set of users that are online on a stream. Do not store online state in the database.
Pick the integration by the stream type: signed streams (JS only), channels (server-side join), or Hotwire (the presence element). Read the set from Rails with the REST API.

Docs: <https://docs.anycable.io/anycable-go/presence>, <https://docs.anycable.io/rails/extensions#presence-tracking>.

## 1. Choose an integration

| The app has | Use | RPC | Section |
|---|---|---|---|
| Hotwire views, a list of users on the page | `<turbo-cable-presence-source>` | No | `hotwire.md` §7 |
| Custom JS with signed streams | `channel.presence.join` on a `streamFromSigned` channel | No | §4 |
| Action Cable channels | `join_presence` in the channel | Yes | §5 |
| Server code that needs the list (jobs, controllers, APIs) | REST API | No | §6 |

Rule: if other users must trust the presence id or info, join from the server (§5). With signed streams, the client sends any id and info it wants.

## 2. Requirements

- AnyCable server 1.6 or later with the broker: `presets = ["broker"]` (the generator default) or `--broker=memory`.
- The AnyCable JS client (`@anycable/web`) with `protocol: "actioncable-v1-ext-json"`. The `@rails/actioncable` client has no presence API.
- Several server nodes: the Redis broker (AnyCable Pro, Redis 7.4+ or Valkey 9.0+). The memory broker keeps presence per node—**not suitable for multi-node setups**.
- Signed streams: presence is on by default (`--streams_presence`). Source: `streams/config.go` in anycable-go.

Settings:

| Setting | Default | Meaning |
|---|---|---|
| `--presence_ttl` (`ANYCABLE_PRESENCE_TTL`) | 15 s | How long a disconnected client stays in the set |

## 3. Lifecycle

- A presence record has an **id** and an **info** object. Use the user id as the presence id.
- Several sessions with the same id are one record. `join` fires for the first session. `leave` fires after the last session leaves.
- A client leaves when it calls `leave`, unsubscribes, or disconnects.
- After a disconnect, the record stays for `presence_ttl`. A page reload or a short network loss causes no `leave`/`join` pair.
- The client re-joins after reconnects automatically. Call `join` once.

Do not:

- update an `online` column from `subscribed`, `unsubscribed` or `disconnect`. AnyCable can skip or delay these calls (`troubleshooting.md`);
- put large or secret data in the info. Every subscriber of the stream gets it.

## 4. Signed streams (JS only)

Render the signed stream name for users who may see the presence:

```erb
<div data-controller="room-presence"
     data-room-presence-stream-value="<%= signed_stream_name([@room, :presence]) %>"
     data-room-presence-user-id-value="<%= current_user.id %>"
     data-room-presence-user-name-value="<%= current_user.name %>">
  <ul data-room-presence-target="list"></ul>
</div>
```

```js
// app/javascript/controllers/room_presence_controller.js
import { Controller } from "@hotwired/stimulus"
import cable from "../cable"

export default class extends Controller {
  static targets = ["list"]
  static values = { stream: String, userId: String, userName: String }

  async connect() {
    this.channel = cable.streamFromSigned(this.streamValue)
    this.unbind = this.channel.on("presence", () => this.render())

    this.channel.presence.join(this.userIdValue, { name: this.userNameValue })
    this.render()
  }

  disconnect() {
    this.unbind()
    // Unsubscribe also leaves the presence set
    this.channel.disconnect()
  }

  async render() {
    // { "<id>": { name: "..." } }; the client keeps it up to date from join/leave events
    const users = await this.channel.presence.info()

    this.listTarget.replaceChildren(...Object.values(users).map(({ name }) => {
      const li = document.createElement("li")
      li.textContent = name
      return li
    }))
  }
}
```

- `channel.on("presence", ({ type, id, info }) => ...)`: `type` is `join`, `leave`, `info` or `error`. A `leave` event has no info.
- `presence.info()` works without `join`. Use it for read-only views, for example an admin page.
- The stream can be the same stream that carries the page updates. A separate `:presence` stream keeps presence events away from other subscribers.

## 5. Channels (server-side join)

Use a channel when the server must set the id and the info. Include the module in the base channel and set the defaults:

```ruby
class ApplicationCable::Channel < ActionCable::Channel::Base
  include AnyCable::Rails::Channel::Presence

  private

  def user_presence_id
    current_user.id
  end

  def user_presence_info
    {name: current_user.name}
  end
end
```

Join in `subscribed`:

```ruby
class RoomChannel < ApplicationCable::Channel
  def subscribed
    room = Room.find(params[:id])
    return reject unless current_user.can_read?(room)

    stream_for room
    join_presence # uses the first stream of this action
  end

  # Optional: hide the user without an unsubscribe, for example "invisible mode"
  def hide
    leave_presence
  end
end
```

API (source: `lib/anycable/rails/channel/presence.rb`):

| Method | Meaning |
|---|---|
| `join_presence(stream = nil, id: user_presence_id, info: user_presence_info)` | Join the presence set of `stream`. Without `stream`, it uses the first stream of the current action. If the action has no streams, it raises `ArgumentError`. |
| `leave_presence(id = user_presence_id)` | Leave the presence set. |
| `user_presence_id` | Default id: the connection identifier. Override it. |
| `user_presence_info` | Default info: none. Override it. |

- Both methods do nothing under the Action Cable server. Tests with the `test` adapter do not see presence.
- The default id is the full connection identifier. Override `user_presence_id`, so that the id is short and stable.

Read the presence on the client with the AnyCable client:

```js
import cable from "./cable"

const channel = cable.subscribeTo("RoomChannel", { id: roomId })

channel.on("presence", ({ type, id, info }) => { /* update the list */ })
const users = await channel.presence.info()
```

Do not call `channel.presence.join` from the client for a channel. The server must join first. Before that, the client gets an error.

## 6. REST API (read the set from Rails)

The AnyCable server returns the presence set of a stream over HTTP. Needs AnyCable server 1.6.9 or later. Source: <https://docs.anycable.io/anycable-go/api>.

```text
GET <server>/api/presence/<url-encoded stream>/users
Authorization: Bearer <api secret>
```

Response:

```json
{"type": "info", "total": 2, "records": [{"id": "1", "info": {"name": "Alice"}}, {"id": "2", "info": {"name": "Bob"}}]}
```

An empty set returns `{"total": 0}` with no `records`.

The stream is the **unsigned** stream name:

| Presence joined with | Stream name in Ruby |
|---|---|
| `signed_stream_name([room, :presence])` or `Turbo::StreamsChannel.signed_stream_name([room, :presence])` | `AnyCable::Rails.stream_name_from([room, :presence])` |
| `stream_for room` + `join_presence` in `RoomChannel` | `RoomChannel.broadcasting_for(room)` |
| `stream_from "room_1"` + `join_presence` | `"room_1"` |

Ruby client:

```ruby
# app/models/room_presence.rb
require "net/http"

class RoomPresence
  # The API secret derives from the AnyCable secret, unless the server has --api_secret
  API_SECRET = -> { OpenSSL::HMAC.hexdigest("SHA256", AnyCable.config.secret, "api-cable") }

  def self.users(room)
    stream = AnyCable::Rails.stream_name_from([room, :presence])
    uri = URI("#{ENV.fetch("ANYCABLE_API_URL")}/presence/#{ERB::Util.url_encode(stream)}/users")

    response = Net::HTTP.get_response(uri, {"Authorization" => "Bearer #{API_SECRET.call}"})
    raise "AnyCable API error: #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body).fetch("records", [])
  end
end
```

- `ANYCABLE_API_URL` is the server address plus `/api`, for example `http://anycable:8080/api` or `http://localhost:8080/api`.
- The API listens on the main server port by default. `--api_port` and `--api_path` change that.
- The server log shows `Handle API requests at ...` at start. No such line means the API is off. The API needs a secret, a separate `--api_port`, or public mode.
- Call the API from the private network when you can. A proxy in front of the server must route `/api` to it.
- Each call is an HTTP request to the server. Do not call it for every page render of a busy page. Cache the result for a few seconds, or render the list on the client.

Quick check from the terminal:

```sh
API_SECRET=$(echo -n 'api-cable' | openssl dgst -sha256 -hmac "$ANYCABLE_SECRET" | awk '{print $2}')
curl -H "Authorization: Bearer $API_SECRET" "http://localhost:8080/api/presence/$(ruby -rerb -e 'print ERB::Util.url_encode(ARGV[0])' 'room_1')/users"
```

## 7. Hotwire

Use `<turbo-cable-presence-source>`. It needs no JS code and no RPC. See `hotwire.md` §7.

## 8. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `presence.info()` rejects with `failed to retrieve presence`, or an `error` presence event | No broker on the server | `presets = ["broker"]` |
| No presence events, nothing in DevTools | The client uses the base protocol or `@rails/actioncable` | `createCable({ protocol: "actioncable-v1-ext-json" })` |
| Users stay in the list after they leave | `presence_ttl` (15 s) after a disconnect | Expected. Lower `--presence_ttl` if needed. |
| Different lists on different users | Several server nodes with the memory broker | Redis broker (AnyCable Pro), or one node |
| One user shows twice | Different presence ids for the same user (for example, a session id) | Use the user id |
| `join_presence` raises `ArgumentError` | No stream in the current action | Call `stream_from`/`stream_for` first, or pass the stream |
| REST API returns `401` | Wrong API secret | Derive it from the same `ANYCABLE_SECRET`, or use `--api_secret` |
| REST API returns `501` | No broker on the server | `presets = ["broker"]` |
| REST API returns an empty set, but users are online | Wrong stream name (signed name, or a different suffix) | Use the unsigned name from the table in §6 |

In the browser, look for `presence` frames in DevTools → Network → WS → Messages. Turn on the client debug log: `createCable({ logLevel: "debug" })`.
