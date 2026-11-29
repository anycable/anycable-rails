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

2. Ask the user how to run the AnyCable server in development. Recommend the option from §8. Do not select it yourself.
3. Run the generator with explicit flags. Without flags, it asks questions in the terminal.

   ```sh
   bin/rails g anycable:setup --rpc=none --development=puma --version=1.6
   ```

   | Flag | Values | Meaning |
   |---|---|---|
   | `--rpc` | `none`, `http`, `grpc` | RPC mode. Without it, the generator detects Hotwire-only apps as `none` and asks otherwise. |
   | `--development` | `bin`, `puma`, `docker`, `skip` | How to run the server locally (§8). Without it, the generator uses `bin` if `bin/dev` and `Procfile.dev` exist, and asks otherwise. |
   | `--version` | for example `1.6` | The `anycable-go` version for `bin/anycable-go`. Default is `latest`. Pin a minor version: the generator writes the latest patch release (for example, `1.6.22`) into `bin/anycable-go`. |
   | `--skip-procfile` | | Do not create `Procfile.dev`. |

4. Read the generator output. It ends with a TODO list. Do every item.

## 3. What the generator changes

| File | Change | Check after |
|---|---|---|
| `config/anycable.yml` | Rails-side config. `broadcast_adapter: http`, a development `secret`, `websocket_url: ws://localhost:8080/cable`. Production values are `~`. | Production gets `ANYCABLE_SECRET` and `ANYCABLE_WEBSOCKET_URL` from env or credentials. |
| `anycable.toml` | Server config: secret, `presets = ["broker"]`, broadcast adapters, `[rpc]`, `[streams] turbo = true`, `whisper = true`. | Only keep development values here. |
| `config/cable.yml` | All adapters except `test` become `any_cable`. | `test` stays `test` unless you run system tests against AnyCable (`testing.md`). |
| Layout `application.html.erb` | Adds `action_cable_meta_tag` (RPC) or `action_cable_with_jwt_meta_tag` (no RPC) after `csp_meta_tag`. | Pass the identifiers to the JWT tag (§4). |
| `config/application.rb` | Adds `config.turbo.signed_stream_verifier_key = AnyCable.config.secret` (Hotwire apps). Adds `require "action_cable/engine"` if missing. | Keep it. Turbo and AnyCable must sign streams with the same key. |
| JS entry point | Replaces `@hotwired/turbo-rails` with `@hotwired/turbo` + `@anycable/web` + `@anycable/turbo-stream`. Installs the packages. | Check that the packages are in `package.json` or `config/importmap.rb`. |
| `config/importmap.rb` | Pins `@hotwired/turbo`, `@anycable/web`, `@anycable/turbo-stream`. Removes the `@hotwired/turbo-rails` pin. | Links with `data-turbo-method` need `status: :see_other` redirects (`hotwire.md` §3). |
| `bin/anycable-go` | Local server binary (downloaded to `bin/dist/`). | Commit the script. `bin/dist/` goes to `.gitignore`. |
| `Procfile.dev`, `bin/dev` (`--development=bin`) | A `ws:` process, and `anycable:` (gRPC only). A `bin/dev` that only runs `rails server` becomes a foreman/overmind script. | `bin/dev` starts all processes. |
| `config/puma.rb` (`--development=puma`) | `plugin :anycable if ENV["ANYCABLE_IN_PUMA"]`, before `plugin :solid_queue`. | §8. |
| Nothing (`--development=docker`) | Prints a Docker Compose snippet only. | Add the services to the Compose file yourself (§8). |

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
| `http_broadcast_url` | `ANYCABLE_HTTP_BROADCAST_URL` | Where to send HTTP broadcasts. Default: `http://localhost:8080/_broadcast` with a secret, port 8090 without. Set it when the server is on another host or port. |
| `http_rpc_mount_path` | `ANYCABLE_HTTP_RPC_MOUNT_PATH` | HTTP RPC endpoint, usually `/_anycable`. |
| `jwt_ttl` | `ANYCABLE_JWT_TTL` | Token lifetime in seconds. Default `3600`. |
| `batch_broadcasts` | `ANYCABLE_BATCH_BROADCASTS` | Send all broadcasts of one request or job in one batch. |
| `socket_id_header` | `ANYCABLE_SOCKET_ID_HEADER` | Header for broadcasts to others. Default `X-Socket-ID`. |
| `access_logs_disabled` | `ANYCABLE_ACCESS_LOGS_DISABLED` | Hide `Started`/`Finished` lines for RPC calls. |

Source: `lib/anycable/rails/config.rb`. Full list: <https://docs.anycable.io/ruby/configuration>.

## 8. Local development

Ask the user how to run the AnyCable server in development. Recommend the option from this table:

| The app has | Recommend | Generator flag |
|---|---|---|
| `Procfile.dev` (and `bin/dev` with foreman or overmind) | A `ws` process in `Procfile.dev` | `--development=bin` |
| No `Procfile.dev` (`bin/dev` runs `rails server`) | The Puma plugin. Do not add a `Procfile.dev` only for AnyCable. | `--development=puma` |
| Development in Docker Compose | A `ws` service with the `anycable/anycable-go` image | `--development=docker` |
| gRPC RPC | `Procfile.dev`. The Puma plugin does not run the gRPC server. | `--development=bin` |

Rules:

- Do not suggest AnyCable Thruster for development. If the app already uses it in development, keep it. Reasons: Puma runs as a child process of `thrust`, so the debugger (`debugger`, `binding.irb`) is difficult to use, and Thruster is a production proxy. System tests with `capybara-thruster` are a different case (`testing.md`).
- Run the local server with `bin/anycable-go` (from `bin/rails g anycable:bin`). Do not use `brew` or `npx`.
- A local setup and a Docker setup can be different. Do not change one to match the other.

`bin/anycable-go` downloads the server binary into `bin/dist/`. To change the version, run `bin/rails g anycable:bin --version=1.6` again.

### Procfile.dev

`bin/dev` runs `Procfile.dev`: `web` (Rails), `ws` (`bin/anycable-go --port 8080`), and `anycable` (gRPC only).

### Puma plugin

The plugin comes with the gem. It runs `bin/anycable-go` together with `bin/rails server`. Source: `lib/puma/plugin/anycable.rb`.

```ruby
# config/puma.rb
plugin :anycable if ENV["ANYCABLE_IN_PUMA"]

# Optional settings, after the plugin line
anycable_log "log/anycable.log"
```

| Setting | Default | Meaning |
|---|---|---|
| `anycable_command` | `"bin/anycable-go"` | The command that starts the server. |
| `anycable_log` | Puma output | A file for the server output. |
| `anycable_pidfile` | `"tmp/pids/anycable.pid"` | Keeps the server PID between Puma restarts. |

The plugin runs only when `ANYCABLE_IN_PUMA` is set. Suggest to the user to set it in `bin/dev`, so that production and tests do not start the server:

```ruby
#!/usr/bin/env ruby
ENV["ANYCABLE_IN_PUMA"] ||= "1"

exec "./bin/rails", "server", *ARGV
```

- The server starts after Puma boots and stops when Puma stops.
- The server stays alive when Puma restarts (`tmp_restart`, `bin/rails restart`).
- If Puma was killed, the next start stops the old server.
- Keep `plugin :anycable` before `plugin :solid_queue`. Puma runs the stop hooks in the order of the plugins. If one hook fails, the next hooks do not run.

### Docker Compose

`--development=docker` does not change the Compose file. It only prints a snippet. Add the services and the env vars yourself:

```yaml
services:
  rails:
    # ...
    environment:
      ANYCABLE_HTTP_BROADCAST_URL: http://ws:8080/_broadcast
    depends_on:
      - ws

  ws:
    image: anycable/anycable-go:1.6
    ports:
      - "8080:8080"
    volumes:
      - ./anycable.toml:/etc/anycable/anycable.toml:ro
    environment:
      ANYCABLE_HOST: "0.0.0.0"
      # HTTP RPC only:
      # ANYCABLE_RPC_HOST: http://rails:3000/_anycable
```

- The server reads `/etc/anycable/anycable.toml`. Override with env vars only the values that are different in Docker.
- With a secret, the server accepts broadcasts on its main port (8080).
- Keep `websocket_url: ws://localhost:8080/cable`. The browser connects from the host.

### Switch back to Action Cable

To switch back to Action Cable quickly, make the adapter configurable:

```yaml
# config/cable.yml
development:
  adapter: <%= ENV.fetch("ACTION_CABLE_ADAPTER", "any_cable") %>
```

## 9. Verify the setup

1. Start the app (`bin/dev`, or `bin/rails s` with the Puma plugin). Check the server log (the `ws` process, or the Puma output) for these lines:
   - `Starting AnyCable <version>`;
   - `RPC controller initialized: <host>` (RPC modes) or `no RPC configured` (`none` mode);
   - `Using in-memory broker` (broker preset);
   - `Handle WebSocket connections at http://localhost:8080/cable`.
2. Open a page in the browser. In DevTools → Network → WS, check that the request goes to port 8080 (not 3000) and gets status 101.
3. Trigger a broadcast and see it arrive. Or run a scripted check: `live-checks.md`.
