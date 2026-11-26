# Installing and configuring AnyCable

Summary: add the gem, run `bin/rails g anycable:setup` with explicit flags, then tune the output.
Prefer the RPC-less setup (JWT + signed streams) when the app has no custom channels.

Docs: <https://docs.anycable.io/rails/getting_started>, <https://docs.anycable.io/getting_started>.

## 1. Choose the RPC mode first

RPC is how the AnyCable server calls Rails to run `Connection#connect` and channel code.

| Mode | Use it when | Gem | Server setting |
|---|---|---|---|
| `none` (standalone) | The app uses only Turbo Streams or `$pubsub` signed streams, and no custom channels | `anycable-rails-core` | `[rpc] implementation = "none"` or `--norpc` |
| `http` | Custom channels, plus a platform with one web service only (Heroku, Render, Cloud Run), or AnyCable+ | `anycable-rails-core` | `ANYCABLE_RPC_HOST=https://app.example.com/_anycable` |
| `grpc` | Custom channels, high load, a separate RPC process is possible | `anycable-rails` | `ANYCABLE_RPC_HOST=rpc-host:50051` |

Decision rules:

1. No files in `app/channels/*_channel.rb` except `application_cable/` → `none`.
2. Custom channels exist → ask the user if they can be replaced with signed streams and whispers (see `realtime-features.md` §1). If yes → `none`.
3. Channels must stay and the platform runs only one service → `http`.
4. Otherwise → `grpc`.

The `none` mode needs JWT authentication. With JWT, `Connection#connect` does not run. Move side effects from `connect` (for example, activity tracking) to a controller or a job before you switch.

Docs: <https://docs.anycable.io/anycable-go/rpc>, <https://docs.anycable.io/ruby/http_rpc>, <https://docs.anycable.io/guides/hotwire>.

## 2. Run the generator

1. Add the gem:

   ```sh
   bundle add anycable-rails-core   # for none or http RPC
   # or
   bundle add anycable-rails        # for gRPC (adds the gRPC server)
   ```

2. Run the generator with explicit flags. Without flags, it asks questions in the terminal.

   ```sh
   bin/rails g anycable:setup --rpc=none --development=bin --version=1.6
   ```

   | Flag | Values | Meaning |
   |---|---|---|
   | `--rpc` | `none`, `http`, `grpc` | RPC mode. Without it, the generator detects Hotwire-only apps as `none` and asks otherwise. |
   | `--development` | `bin`, `docker`, `skip` | How to run the server locally. `bin` adds `bin/anycable-go` and a `Procfile.dev` entry. If `bin/dev` and `Procfile.dev` exist, the generator always uses `bin`. |
   | `--version` | for example `1.6` | The `anycable-go` version for `bin/anycable-go`. Default is `latest`. Pin a version. |

3. Read the generator output. It ends with a TODO list. Do every item.

## 3. What the generator changes

| File | Change | Check after |
|---|---|---|
| `config/anycable.yml` | Rails-side config. `broadcast_adapter: http`, a development `secret`, `websocket_url: ws://localhost:8080/cable`. Production values are `~`. | Production gets `ANYCABLE_SECRET` and `ANYCABLE_WEBSOCKET_URL` from env or credentials. |
| `anycable.toml` | Server config: secret, `presets = ["broker"]`, broadcast adapters, `[rpc]`, `[streams] turbo = true`, `whisper = true`. | Only keep development values here. |
| `config/cable.yml` | All adapters except `test` become `any_cable`. | `test` stays `test` unless you run system tests against AnyCable (`testing.md`). |
| Layout `application.html.erb` | Adds `action_cable_meta_tag` (RPC) or `action_cable_with_jwt_meta_tag` (no RPC) after `csp_meta_tag`. | Pass the identifiers to the JWT tag (§4). |
| `config/application.rb` | Adds `config.turbo.signed_stream_verifier_key = AnyCable.config.secret` (Hotwire apps). Adds `require "action_cable/engine"` if missing. | Keep it. Turbo and AnyCable must sign streams with the same key. |
| JS entry point | Replaces `@hotwired/turbo-rails` with `@hotwired/turbo` + `@anycable/web` + `@anycable/turbo-stream`. Installs the packages. | Check that the packages are in `package.json` or `config/importmap.rb`. |
| `bin/anycable-go`, `Procfile.dev`, `bin/dev` | Local server binary (downloaded to `bin/dist/`) and a `ws:` process. | See the warning below. |

Known generator issues (anycable-rails 1.6.x):

- A new `Procfile.dev` has an `anycable: bundle exec anycable` line in `none` mode too. That is the gRPC server. Remove the line if the RPC mode is not `grpc`.
- The generator does not detect `package-lock.json`. With npm, run `npm install @anycable/web @anycable/turbo-stream` yourself.
- `--skip-procfile` has no effect.

The generator also runs RuboCop compatibility checks if RuboCop is in the bundle. Fix every `AnyCable/*` offense (see <https://docs.anycable.io/rails/compatibility>).

## 4. Authentication

Use JWT. Use cookies only when RPC is on and the WebSocket host shares the cookie domain.

**JWT in the layout.** The keyword names must match `identified_by` in `ApplicationCable::Connection`:

```erb
<%= action_cable_with_jwt_meta_tag(user: current_user) if current_user %>
```

- The helper puts the token into the URL (`?jid=<token>`). `@anycable/web` reads the URL from the `action-cable-url` meta tag.
- `anycable_token_meta_tag(user: current_user)` is the alternative: it renders `<meta name="cable-token">` and keeps the URL clean.
- The token lives 1 hour by default (`jwt_ttl`). Add a token refresher on the client (`realtime-features.md` §2).
- Guests: in `none` mode, a client without a token cannot connect (`Auth Failed`). If guests need live updates, render the tag without the `if` and with no identifiers for guests. Signed streams then do the access control.

**JWT with the Action Cable server too** (for example, in tests or during a migration):

```ruby
module ApplicationCable
  class Connection < ActionCable::Connection::Base
    prepend AnyCable::Rails::Ext::JWT

    identified_by :user

    def connect
      return identify_from_anycable_jwt! if anycable_jwt_present?

      self.user = find_verified_user
    end
  end
end
```

**Cookies (RPC only).** AnyCable runs `connect` through RPC with the request cookies. Devise/Warden works automatically. If the WebSocket server is on a subdomain, share the session cookie:

```ruby
# config/initializers/session_store.rb
Rails.application.config.session_store :cookie_store, key: "_app_session", domain: :all
```

Shared cookies do not work across `*.herokuapp.com` or `*.fly.dev` subdomains. Use JWT there.

Docs: <https://docs.anycable.io/rails/authentication>, <https://docs.anycable.io/anycable-go/jwt_identification>.

## 5. Client setup

Create one cable for the whole page:

```js
// app/javascript/cable.js
import { createCable } from "@anycable/web"

// The extended protocol enables session recovery, reliable streams and presence
export default createCable({ protocol: "actioncable-v1-ext-json" })
```

Hotwire apps:

```js
import "@hotwired/turbo"
import { start } from "@anycable/turbo-stream"
import cable from "./cable"

// Avoid resubscriptions during Turbo navigation and morphing
start(cable, { delayedUnsubscribe: true })
```

Apps with channels and `@rails/actioncable` code: replace `createConsumer` from `@rails/actioncable` with the one from `@anycable/web`. The subscription code stays the same:

```js
import { createConsumer } from "@anycable/web"

export default createConsumer()
```

The client reads the URL from `<meta name="action-cable-url">`. Put the meta tag in `<head>` before the JS.

With a Content Security Policy, add the WebSocket origin to `connect_src`.

Docs: <https://docs.anycable.io/guides/client-side>, <https://github.com/anycable/anycable-client>.

## 6. Broadcast adapter and broker

The broadcast adapter carries messages from Rails to the AnyCable server.

| Adapter | Use it when | Notes |
|---|---|---|
| `http` (default from the generator) | Most apps. No extra infrastructure. | Works with reliable streams. With a secret set, the server accepts broadcasts on its main port at `/_broadcast` with a bearer token. |
| `redisx` | The app already runs Redis and you want to decouple Rails from the server address | Needs the `redis` gem and Redis 6.2+. Works with reliable streams. |
| `nats` | Multi-node servers with embedded NATS | Needs `nats-pure`. |
| `redis` (legacy) | Avoid. | Does not work with reliable streams. |

The broker keeps stream history and sessions. It enables reliable streams and presence.

- One server node: `presets = ["broker"]` (the generator default) uses an in-memory broker.
- Several server nodes: add `--pubsub=redis` or `--pubsub=nats`. A shared broker for history (Redis) is an AnyCable Pro feature.

Docs: <https://docs.anycable.io/anycable-go/broadcasting>, <https://docs.anycable.io/anycable-go/reliable_streams>, <https://docs.anycable.io/anycable-go/broker>.

## 7. Rails-side settings

Set these in `config/anycable.yml`, Rails credentials (`anycable:` key), or `ANYCABLE_*` env vars.

| Setting | Env var | Meaning |
|---|---|---|
| `secret` | `ANYCABLE_SECRET` | Shared secret for JWT, signed streams, broadcasts and HTTP RPC. Must match the server. |
| `websocket_url` | `ANYCABLE_WEBSOCKET_URL` | Public WebSocket URL. Sets `config.action_cable.url`. |
| `broadcast_adapter` | `ANYCABLE_BROADCAST_ADAPTER` | `http`, `redisx`, `nats`, `redis`. |
| `http_broadcast_url` | `ANYCABLE_HTTP_BROADCAST_URL` | Where to send HTTP broadcasts. Set it explicitly outside development. |
| `http_rpc_mount_path` | `ANYCABLE_HTTP_RPC_MOUNT_PATH` | HTTP RPC endpoint, usually `/_anycable`. |
| `jwt_ttl` | `ANYCABLE_JWT_TTL` | Token lifetime in seconds. Default `3600`. |
| `batch_broadcasts` | `ANYCABLE_BATCH_BROADCASTS` | Send all broadcasts of one request or job in one batch. |
| `socket_id_header` | `ANYCABLE_SOCKET_ID_HEADER` | Header for broadcasts to others. Default `X-Socket-ID`. |
| `access_logs_disabled` | `ANYCABLE_ACCESS_LOGS_DISABLED` | Hide `Started`/`Finished` lines for RPC calls. |

Source: `lib/anycable/rails/config.rb`. Full list: <https://docs.anycable.io/ruby/configuration>.

## 8. Local development

- `bin/dev` runs `Procfile.dev`: `web` (Rails), `ws` (`bin/anycable-go --port 8080`), and `anycable` (gRPC only).
- `bin/anycable-go` downloads the server binary into `bin/dist/`. Pin the version with `bin/rails g anycable:bin --version=1.6.x`.
- Other ways to get the server: `brew install anycable-go`, or `npm install --save-dev @anycable/anycable-go` and then `npx anycable-go`.
- To switch back to Action Cable quickly, make the adapter configurable:

  ```yaml
  # config/cable.yml
  development:
    adapter: <%= ENV.fetch("ACTION_CABLE_ADAPTER", "any_cable") %>
  ```

## 9. Verify the setup

1. Start `bin/dev`. Check the `ws` log for these lines:
   - `Starting AnyCable <version>`;
   - `RPC controller initialized: <host>` (RPC modes) or `no RPC configured` (`none` mode);
   - `Using in-memory broker` (broker preset);
   - `Handle WebSocket connections at http://localhost:8080/cable`.
2. Open a page in the browser. In DevTools → Network → WS, check that the request goes to port 8080 (not 3000) and gets status 101.
3. Trigger a broadcast and see it arrive. Or run a scripted check: `live-checks.md`.
