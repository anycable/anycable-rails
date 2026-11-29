# Deploying AnyCable

Summary: pick the option that matches the app's platform. For one server, use AnyCable Thruster.
For a managed server, use AnyCable+. Run the WebSocket server separately from Rails when you need deploys with no disconnects.

Docs: <https://docs.anycable.io/deployment>.

## 1. Choose an option

| Option | Use it when | WebSocket URL | RPC |
|---|---|---|---|
| AnyCable Thruster | Rails 8 Dockerfile with Thruster, one server (Kamal single host) | Same host, `/cable` | none or HTTP |
| AnyCable+ (<https://plus.anycable.io>) | You do not want to run the server yourself | Managed host, for example `wss://<name>.fly.dev/cable` | none or HTTP |
| Separate server (Docker image, Kamal accessory) | Many clients, several app servers, deploys with no disconnects | Own subdomain, for example `wss://ws.example.com/cable` | any |
| Heroku | The app runs on Heroku | Separate Heroku app | HTTP (simple) or gRPC (buildpack) |
| Fly.io | The app runs on Fly | Separate Fly app | gRPC or HTTP |

A separate WebSocket domain means cookies do not reach the server unless the domains share a parent. Use JWT with any separate host.

## 2. Production checklist

For every option:

1. Set the same `ANYCABLE_SECRET` on the Rails side and the server side.
2. Set `ANYCABLE_WEBSOCKET_URL` on the Rails side (`wss://...`).
3. Set the broadcast target on the Rails side: `ANYCABLE_HTTP_BROADCAST_URL` (for `http`) or `REDIS_URL` / `ANYCABLE_REDIS_URL` (for `redisx`).
4. Set the RPC target on the server side: `ANYCABLE_RPC_HOST`, or `ANYCABLE_NORPC=true`.
5. Hotwire apps: `ANYCABLE_TURBO_STREAMS=true` on the server (or `[streams] turbo = true`).
6. Set `ANYCABLE_ALLOWED_ORIGINS` on the server (for example `example.com,*.example.com`).
7. With gRPC: keep the database pool larger than the gRPC worker pool (`rpc_pool_size`, default 30).
8. Add the WebSocket origin to the CSP `connect_src`.
9. Read the connection avalanche section in `troubleshooting.md` §5 before the first production deploy with many clients.

Server env vars: <https://docs.anycable.io/anycable-go/configuration>. Rails env vars: <https://docs.anycable.io/ruby/configuration>.

## 3. AnyCable Thruster

AnyCable Thruster is a fork of the Thruster proxy by Basecamp with the AnyCable server inside. It serves WebSockets on `/cable` of the app host.

1. Replace the gem: `bundle remove thruster && bundle add anycable-thruster`.
2. Keep the Dockerfile command: `CMD ["./bin/thrust", "./bin/rails", "server"]`.
3. Configure the server with `ANYCABLE_*` env vars, or with `ANYCABLE_OPT="--flag=value ..."`. Do not use `anycable.toml` in production:
   - AnyCable Thruster reads `anycable.toml` from the working directory (`/rails` in the image).
   - The development file has a development secret and `debug = true`.
   - Add `/anycable.toml` to `.dockerignore`.
4. Choose the RPC mode:
   - none: `ANYCABLE_NORPC=true`;
   - HTTP: `ANYCABLE_RPC_HOST=http://localhost:3000/_anycable` (the Rails port inside the container) and `http_rpc_mount_path: /_anycable`.
5. Set `ANYCABLE_WEBSOCKET_URL=wss://app.example.com/cable`.
6. Broadcasts: the defaults of the server and Rails match. No settings are necessary:
   - with a secret, the server accepts broadcasts on its main port (8080), and Rails sends them to `http://localhost:8080/_broadcast`;
   - without a secret, both use port 8090.

   Set `ANYCABLE_HTTP_BROADCAST_URL` only when you change `ANYCABLE_PORT` or `ANYCABLE_HTTP_BROADCAST_PORT`. Use the same port in the URL. Sources: `cli/options.go` (anycable-go), `Config#http_broadcast_url` (the `anycable-core` gem).

Trade-off: every app deploy restarts the WebSocket server. All clients reconnect.

Repository: <https://github.com/anycable/thruster>.

## 4. AnyCable+

AnyCable+ runs the server for you. Manage cables in the dashboard or with the `anycable-plus` CLI.

### The `anycable-plus` CLI

If the user chooses AnyCable+, suggest the CLI. It creates cables and prints their settings in the terminal.

1. Install the CLI. Then restart the shell.

   ```sh
   curl -LSs https://anycable-plus.terminalwire.sh/stable | bash
   ```

2. Log in. The command opens the browser. The user must approve the login there.

   ```sh
   anycable-plus login
   ```

3. Create a cable. Pass the app secret, so that JWT and signed streams work:

   ```sh
   anycable-plus cable create my-app --framework=hotwire --secret="$ANYCABLE_SECRET" --wait
   ```

   | Option | Meaning |
   |---|---|
   | `--framework` | `default`, `rails`, `hotwire`, `js`, `laravel`. Fills in the configuration for the framework. |
   | `--secret` | The AnyCable secret. Use the same value as on the Rails side. |
   | `--rpc_host` | The HTTP RPC URL, for example `https://app.example.com/_anycable`. Only for apps with channels. |
   | `--public` | Public mode: no secret. |
   | `--wait` | Wait until the cable is ready, then print its settings. |

4. Print the settings at any time: `anycable-plus cable info <id>`. Get the id from `anycable-plus cables`.

Other commands: `anycable-plus cable update <id> --secret=... --rpc_host=...`, `anycable-plus cable destroy <id>`, `anycable-plus whoami`.

Run `anycable-plus help` for the full list. CLI page: <https://anycable-plus.terminalwire.sh>.

### Settings

`cable info` and the dashboard give the values for each setting:

| Value | Rails setting |
|---|---|
| WebSocket URL | `ANYCABLE_WEBSOCKET_URL` |
| Secret | `ANYCABLE_SECRET` |
| Broadcast URL | `ANYCABLE_HTTP_BROADCAST_URL` |
| Broadcast key | `ANYCABLE_BROADCAST_KEY` |
| RPC URL (you enter it) | Your app's HTTP RPC endpoint, for example `https://app.example.com/_anycable` |
| RPC secret | `ANYCABLE_HTTP_RPC_SECRET` |

Use `broadcast_adapter: http`. Use HTTP RPC or no RPC. gRPC is not available.

## 5. Separate server: Docker and Kamal

- Image: `anycable/anycable-go:1.6` (Pro: `ghcr.io/anycable/anycable-go-pro`).
- Set `ANYCABLE_HOST=0.0.0.0` in containers.
- Health check path: `/health`.

Kamal accessory (from <https://docs.anycable.io/deployment/kamal>):

```yaml
accessories:
  anycable-go:
    image: anycable/anycable-go:1.6
    host: 192.168.0.1
    proxy:
      host: ws.example.com
      ssl: true
      app_port: 8080
      healthcheck:
        path: /health
    env:
      clear:
        ANYCABLE_HOST: "0.0.0.0"
        ANYCABLE_PORT: 8080
        ANYCABLE_BROADCAST_ADAPTER: http
        ANYCABLE_HTTP_BROADCAST_PORT: 8080
      secret:
        - ANYCABLE_SECRET
```

- The server accepts broadcasts on the proxied port. The secret protects the endpoint. Set `ANYCABLE_HTTP_BROADCAST_URL=https://ws.example.com/_broadcast` on the Rails side.
- Add the RPC setting to `env.clear`: `ANYCABLE_NORPC: true`, an HTTP RPC URL, or the gRPC role address.
- The gRPC server runs as a separate role: `cmd: bundle exec anycable`, `proxy: false`.
- Kamal Proxy does not proxy gRPC. Connect over the Docker network alias.
- Read the Kamal guide for the rolling deploy hook of the RPC role.

Docs: <https://docs.anycable.io/deployment/docker>, <https://docs.anycable.io/deployment/kamal>, <https://docs.anycable.io/deployment/kubernetes>.

## 6. Heroku

- Simple path: HTTP RPC. Deploy the server as a second Heroku app (the deploy button or the Docker image).
- Server app env: `ANYCABLE_RPC_HOST=https://<app>.herokuapp.com/_anycable`, `ANYCABLE_SECRET`.
- Turn on Dyno Metadata, or set `ANYCABLE_HOST=0.0.0.0`.
- Standard dynos limit open files to 10 000. That limits connections per dyno.
- gRPC on Heroku needs the `heroku-anycable-go` buildpack and a second app. Read the guide.

Docs: <https://docs.anycable.io/deployment/heroku>.

## 7. Fly.io

- Run the server as a separate Fly app. Use the `.internal` network for RPC and broadcasts.
- `ANYCABLE_FLY_WS_APP_NAME` (Rails side) and `ANYCABLE_FLY_RPC_APP_NAME` (server side) let presets build the internal addresses.
- Prefer `ANYCABLE_WEBSOCKET_URL` over custom env vars for the public URL.

Docs: <https://docs.anycable.io/deployment/fly>.

## 8. AnyCable Pro

Suggest Pro when the app needs one of these:

- a shared broker for reliable streams and presence on several server nodes (Redis broker);
- adaptive RPC concurrency (`--rpc_concurrency=0`);
- slow drain on shutdown (`ANYCABLE_SHUTDOWN_SLOWDRAIN=true`);
- binary formats (Msgpack, Protobuf), long polling, less memory per connection.

Docs: <https://docs.anycable.io/pro>.

## 9. Load balancers and proxies

- Use the "least connections" strategy for WebSocket servers.
- Allow long-lived connections: raise the proxy idle timeout above the ping interval (3 s by default).
- NGINX needs `proxy_set_header Upgrade` and `Connection "upgrade"`.

Docs: <https://docs.anycable.io/deployment/load_balancing>.
