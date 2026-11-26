# Troubleshooting AnyCable

Summary: find which hop fails, then fix that hop. There are four hops:

```
browser ──(1) WebSocket──▶ AnyCable server ──(2) RPC──▶ Rails
Rails ──(3) broadcast──▶ AnyCable server ──(4) message──▶ browser
```

Read the official page for the full list of known problems: <https://docs.anycable.io/troubleshooting>.
Do not guess. Collect evidence from the browser, the server log and the Rails log first. Then check the hop with a script (`live-checks.md`).

## 1. Symptom map

| Symptom | Likely cause | Check |
|---|---|---|
| `No route matches [GET] "/cable"` in the Rails log | The client connects to Rails, not to AnyCable | The `action-cable-url` meta tag is present, comes before the JS, and has the AnyCable URL. `websocket_url` is set. |
| `NotImplementedError` in `subscription_adapter/base.rb` | Same: Action Cable serves the connection | Remove `mount ActionCable.server` from routes. Check the proxy target for `/cable`. |
| Client gets `disconnect` with `reason: "unauthorized"`. Server debug log: `controller authenticate ... response.status=failure` or `no token is found` | JWT missing or expired, wrong secret, cookies do not reach the server | JWT: the token is in the URL or meta tag, and the secrets match. Cookies: same parent domain, `domain: :all`, same `secret_key_base` for web and RPC. |
| `reject_subscription` for `Turbo::StreamsChannel`. Server debug log: `subscription rejected` | The Turbo verifier key differs from the AnyCable secret, or turbo streams are off on the server | `config.turbo.signed_stream_verifier_key = AnyCable.config.secret`. Server: `ANYCABLE_TURBO_STREAMS=true`. |
| Subscription confirmed, broadcasts never arrive | The broadcast does not reach the server: wrong adapter, URL, key or Redis channel | Rails log shows the broadcast. Server log (debug) shows the incoming broadcast. Compare `broadcast_adapter`, `http_broadcast_url`, `broadcast_key` on both sides. |
| A broadcast from `bin/rails runner` or a rake task is lost | The `http` adapter sends from a background thread. The process exits first. | Call `AnyCable.broadcast_adapter.shutdown` at the end of the script. Jobs and web requests are not affected. |
| Instance variable is `nil` in a channel action | Channel objects do not live between calls | `state_attr_accessor` or `params` (<https://docs.anycable.io/rails/channels_state>). |
| `Connection#connect` side effects missing | JWT is on. AnyCable does not call `connect` with JWT. | Move the code to a controller or a job. |
| `disconnect`/`unsubscribed` not called, or called late | Disconnect calls are rate-limited and can be lost on shutdown. Restored sessions skip them. | Do not build state on these callbacks. Use presence. See `--disconnect_mode` in <https://docs.anycable.io/anycable-go/configuration>. |
| Client disconnects every hour with `token_expired` | JWT TTL (`jwt_ttl`, 1 hour) without a token refresher | Add `tokenRefresher` in the JS client (`realtime-features.md` §2). |
| Client reconnects in a loop, "stale connection" in the client log | Proxy or load balancer closes idle connections, or ping intervals differ | Proxy idle timeout. Server `--ping_interval` and client `pingInterval` must match. |
| `too many open files` | OS file descriptor limit | Raise `ulimit -n`. See <https://docs.anycable.io/anycable-go/os_tuning>. |
| Subscriptions time out under load | RPC is slow or the RPC pool is full | `rpc_pending_num` metric. Tune RPC concurrency (<https://docs.anycable.io/anycable-go/rpc>). |
| Many connections per user (`clients_uniq_num` ≪ `clients_num`) | A new cable per component or per Turbo visit | One cable module, imported everywhere. Not `@hotwired/turbo-rails` together with `@anycable/turbo-stream`. |
| Duplicate messages after a reconnect | At-least-once delivery with reliable streams | Make updates idempotent (stable DOM ids, `replace`). |

## 2. Where to look: the AnyCable server

- Turn on debug logs: `ANYCABLE_DEBUG=true` (or `--debug`). Debug logs show each command per session (`sid=...`) and each broadcast.
- The boot log shows the version, the open file limit, the RPC mode, the broker and the broadcast endpoints. Read it first.
- `/health` returns 200 when the server runs.
- Metrics: `--metrics_http=/metrics` (Prometheus) or `--metrics_log` (periodic log line). Watch these:

  | Metric | Meaning |
  |---|---|
  | `clients_num`, `clients_uniq_num` | Connections and unique identifiers |
  | `rpc_pending_num` | RPC calls that wait. Growth means RPC is the bottleneck. |
  | `rpc_error_total`, `rpc_timeouts_total` | RPC failures |
  | `failed_auths_total` | Rejected connections |
  | `broadcast_msg_total` | Broadcasts received from Rails |
  | `disconnect_queue_size` | Pending disconnect calls. Spikes mean mass disconnects. |

- Session ids (`sid`) also appear in the Rails RPC log as `[AnyCable sid=...]`. Use them to connect the two logs.

Docs: <https://docs.anycable.io/anycable-go/instrumentation>, <https://docs.anycable.io/anycable-go/tracing>.

## 3. Where to look: Rails

- RPC calls go to `Rails.logger`. Set `access_logs_disabled: false` to see `Started`/`Finished` lines for each RPC call.
- gRPC server debug: `ANYCABLE_DEBUG=1 bundle exec anycable`.
- Exceptions in channels go to `Rails.error.report` (Rails 7+). Custom handler: `AnyCable.capture_exception { |ex, method, message| ... }`.
- The gRPC server (`bundle exec anycable`) logs `Broadcasting HTTP url: ...` at start. In other modes, check the URL in a console (next item).
- The server logs where it accepts broadcasts: `Accept broadcast requests at http://...:8080/_broadcast (authorization required)`. Compare it with `http_broadcast_url`.
- Check the effective config in a console: `AnyCable.config.to_h.slice(:broadcast_adapter, :http_broadcast_url, :websocket_url)`.

Docs: <https://docs.anycable.io/ruby/logging>, <https://docs.anycable.io/ruby/exceptions>.

## 4. Where to look: the browser

**DevTools → Network → WS filter:**

1. Reload the page with DevTools open. DevTools records frames only while it is open.
2. No WebSocket request: the client did not start. Check the JS entry point and the meta tag.
3. Check the request URL. It must point to the AnyCable server. It must contain `jid=` when you use JWT in the URL.
4. Check the status. 101 is good. A 404 means the request went to Rails.
5. Check `Sec-WebSocket-Protocol`: `actioncable-v1-ext-json` for the extended protocol.
6. Open **Messages**. Expect `welcome`, then `confirm_subscription` for each stream. Look for `reject_subscription` and `disconnect` with a `reason` (`unauthorized`, `token_expired`, `server_restart`).
7. Pings arrive every 3 seconds. Type a message type (`confirm`, `reject`, `disconnect`) in the filter box to find the frames you need.

**AnyCable JS client debug mode:**

```js
const cable = createCable({ logLevel: "debug" })

// Development only: inspect the cable from the console
if (process.env.NODE_ENV === "development") window.cable = cable
```

- `cable.state` is `idle`, `connecting`, `connected`, `disconnected` or `closed`.
- `cable.on("disconnect", (ev) => console.log(ev.reason))` shows why the connection dropped.
- `channel.on("close", ...)` fires on rejection.

Docs: <https://github.com/anycable/anycable-client#readme>.

## 5. Connection avalanches and deploys

An avalanche (aka _reconnect storm_) happens when many clients reconnect at the same time: after a deploy, a restart or an outage.
Each reconnect can call RPC (connect + subscribe for every stream). Rails can fall over.

Read: <https://evilmartians.com/chronicles/connection-avalanche-safety-tips-and-prepping-for-realtime-applications>.

**Reduce the cost of a reconnect:**

1. Use JWT and signed streams. Then a reconnect does not call RPC.
2. Use the extended protocol (`actioncable-v1-ext-json`) with the broker. Clients restore sessions after short drops without re-authentication.
3. Keep the default JS reconnect strategy (exponential backoff with jitter). Do not write your own retry loop.
4. Under heavy load, subscribe one at a time: `createCable({ concurrentSubscribes: false })`.

**Reduce the number of reconnects:**

1. Run the WebSocket server separately from Rails. App deploys then restart only RPC. Clients stay connected.
2. Restart WebSocket servers one at a time (rolling update with `maxUnavailable: 0`).
3. Give the server time to drain: raise `--shutdown_timeout`. AnyCable Pro has slow drain (`ANYCABLE_SHUTDOWN_SLOWDRAIN=true`).
4. Do not deploy the WebSocket server at peak time.

**Make RPC hold the spike:**

1. gRPC: keep `--rpc_concurrency` (server) a bit lower than `rpc_pool_size` (Rails). Keep the database pool at least `rpc_pool_size`.
2. Set `--rpc_request_timeout`.
3. Watch `rpc_pending_num` and `disconnect_queue_size` during deploys.

Load testing: <https://docs.anycable.io/deployment/load_testing>.

## 6. Hotwire caveats

- Use `@anycable/turbo-stream`, not `@hotwired/turbo-rails`. The `turbo-rails` package registers `<turbo-cable-stream-source>` and creates its own `@rails/actioncable` consumer. With both packages, the page opens two connections or uses the wrong one.
- Other imports of `@hotwired/turbo-rails` (for example, in a Stimulus controller or a gem's JS) bring the second consumer back. Search the JS for `turbo-rails`.
- Without `delayedUnsubscribe`, every navigation or morph can unsubscribe and subscribe again.
- Rejected Turbo subscriptions (server debug log: `subscription failed` with `verification failed`): the Turbo verifier key differs from the AnyCable secret. See the symptom table in §1.
- Broadcasts to others reach the author anyway: the broadcast runs in a `_later_` job, or the request has no `X-Socket-ID` header.

Setup, options and fixes: `hotwire.md`.
