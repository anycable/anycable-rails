# Live checks from the command line

Summary: use wsdirector to connect, subscribe and wait for a broadcast without a browser.
The skill ships two scenarios: `scenarios/signed-stream.yml` and `scenarios/channel.yml`.
Run them against a local server or a live one. A failed step tells you which hop is broken.

wsdirector: <https://github.com/palkan/wsdirector>.

## 1. Install

```sh
gem install wsdirector-cli
```

Do not add it to the app's Gemfile. It is a standalone tool.

## 2. Collect the inputs

| Input | How to get it |
|---|---|
| WebSocket URL | The `action-cable-url` meta tag content without the query, or `AnyCable.config.websocket_url`. Local default: `ws://localhost:8080/cable`. |
| JWT | The `jid` value from the `action-cable-url` meta tag, the `cable-token` meta tag, or `bin/rails runner 'puts AnyCable::JWT.encode({user: User.first})'`. The keys must match `identified_by`. |
| Signed stream name | The `signed-stream-name` attribute of `<turbo-cable-stream-source>` in the page HTML, or `bin/rails runner 'puts Turbo::StreamsChannel.signed_stream_name([Chat.first, :messages])'`. For `$pubsub` streams: `AnyCable::Rails.signed_stream_name(...)`. |
| Cookie (RPC + cookie auth) | DevTools → Network → the `/cable` request → Request Headers → `Cookie`. Copy the whole value. |
| Origin | The app URL, for example `https://app.example.com`. Needed when the server checks `allowed_origins`. |

Pass the cookie through `COOKIE` as a raw header. Do not use wsdirector's `cookies:` option for Rails session cookies: it URL-encodes the value again, and Rails cannot read the session.

A JWT expires after `jwt_ttl` (1 hour by default). A check with an old token fails with `Auth Failed` or `Action failed: #receive`. Make a new token for each check.

A token and a cookie are credentials. Do not paste them into files that go to git. Pass them as env vars.

## 3. Check a signed stream (Turbo Streams, `$pubsub`)

The commands assume the skill is installed in `.claude/skills/anycable-rails`. Change the path if it is installed elsewhere.

```sh
STREAM="<signed name>" JWT="<token>" \
  wsdirector -f .claude/skills/anycable-rails/scenarios/signed-stream.yml -u ws://localhost:8080/cable
```

In a second shell, trigger a broadcast:

```sh
bin/rails runner 'Turbo::StreamsChannel.broadcast_append_to([Chat.first, :messages], target: "messages", html: "<p>ping</p>"); AnyCable.broadcast_adapter.shutdown'
```

`AnyCable.broadcast_adapter.shutdown` makes the `http` adapter send the queued message before the process exits. Without it, the broadcast can be lost.

Options (env vars):

- `CHANNEL='$pubsub'` for `$pubsub` streams. Default: `Turbo::StreamsChannel`.
- `TIMEOUT=0` checks only the connection and the subscription.
- `COOKIE`, `ORIGIN` add headers.
- `-s 10` runs 10 clients at the same time.

## 4. Check a custom channel (RPC)

```sh
CHANNEL=ChatChannel PARAMS='{"room_id":1}' \
  ACTION=speak DATA='{"text":"hi"}' EXPECT='{"text":"hi"}' \
  COOKIE='_app_session=...' \
  wsdirector -f .claude/skills/anycable-rails/scenarios/channel.yml -u ws://localhost:8080/cable -s 2
```

- Each client subscribes, waits for all clients (`wait_all`), performs `ACTION`, and waits for a message on the subscription.
- `EXPECT` is a partial match on the message payload. Without it, any message passes.
- Without `ACTION`, the clients only wait. Trigger the broadcast from another shell.
- Use `JWT` instead of `COOKIE` for JWT authentication.

## 5. Read the result

Success: `N clients, 0 failures`. With `print: true`, wsdirector also prints each received message.

| Output | Meaning | Next step |
|---|---|---|
| `WebSocket::Error::Handshake::InvalidStatusCode` | The HTTP upgrade failed: wrong URL or path, the origin is not allowed, or a proxy blocks WebSockets | `curl -i <http-url>/health`. Check `ANYCABLE_ALLOWED_ORIGINS` and add `ORIGIN`. |
| `got: Auth Failed` | The server rejected the connection: no token, an invalid or expired token, or `connect` rejected it | Check the token and the secret. With `none` RPC, every client needs a token. |
| `got: Auth Error` | The RPC call failed: Rails is down, wrong `rpc_host`, or an exception in `connect` | Check the Rails log and the RPC settings. |
| `Subscription rejected to {...}` | The signature is invalid, turbo streams are off, or the channel called `reject` | Signed streams: the verifier key and the secret. Channels: the `subscribed` code and the params. |
| `Expected to receive ... but nothing has been received` | The subscription works, but no broadcast arrived | Check the broadcast hop (`troubleshooting.md` §1). Watch the server debug log for the incoming broadcast. |
| `expected: ... ++ got: ...` with another payload | A message arrived but does not match `EXPECT` | Compare the payloads. |

Add `-vv` for a per-client log of every frame.

## 6. Write your own scenario

Start from the shipped files. Main building blocks for `protocol: "action_cable"`:

```yaml
- client:
    name: "watcher"
    multiplier: ":scale"           # -s N controls the number of clients
    protocol: "action_cable"       # handles welcome and pings
    connection_options:
      query: { jid: "<%= ENV["JWT"] %>" }
      headers: { "Origin": "https://app.example.com" }
    actions:
      - subscribe:
          channel: "PresenceChannel"
          params: { room_id: 1 }
      - wait_all                   # sync all clients
      - perform:
          channel: "PresenceChannel"
          params: { room_id: 1 }
          action: "ping"
          data: { text: "hi" }
      - receive:
          channel: "PresenceChannel"
          params: { room_id: 1 }
          data>: { type: "joined" } # partial match on a JSON payload
      - sleep: { time: 1, shift: 0.5 }
```

Rules:

- Scenarios are ERB templates. Use `ENV` for secrets and dynamic values.
- `receive` with `channel:` matches the payload. A Turbo payload is an HTML string, so a partial `data>:` match on it fails. Match the raw `identifier` instead, as `signed-stream.yml` does.
- wsdirector builds the identifier as params first, then `channel`. A raw `identifier` string must use the same key order.
- Without `protocol: "action_cable"`, wsdirector does not skip pings. Raw `receive` steps then get pings first.
- Whispers: send a raw `{"command":"whisper","identifier":"...","data":{...}}` frame with `send`. See `examples/cursors.yml` in the wsdirector repository.

## 7. Check a live (production) server

1. Get a token for a test user. Do not use a real customer's token.
2. Use `wss://` and the production host.
3. Start with `TIMEOUT=0` and one client. This checks TLS, the proxy, auth and signatures.
4. Then check delivery with a broadcast to a test-only stream.
5. Do not run large `-s` values against production. That is a load test. Read <https://docs.anycable.io/deployment/load_testing> and agree on it with the user first.
