---
name: anycable-rails
description: Install, configure, deploy, debug and build real-time features with AnyCable in a Ruby on Rails app. Use when the user wants to add AnyCable or replace Action Cable, set up WebSockets for Hotwire/Turbo Streams, or deploy AnyCable (Thruster, Kamal, Docker, Heroku, Fly, AnyCable+). Also use when WebSocket connections fail, broadcasts do not arrive, subscriptions are rejected, clients reconnect in a loop, or a deploy causes a reconnection spike/storm. Also use when you build any live feature (chat, notifications, live updates, typing indicators, cursors, presence/online lists, live dashboards, `turbo_stream_from`, `broadcast_*_to`, Action Cable channels) in an app that uses or may use AnyCable.
---

# AnyCable on Rails

AnyCable is a real-time server that replaces the Action Cable server in a Rails app.
The `anycable-rails` gem connects Rails to the AnyCable server (`anycable-go`).
Channels, `turbo_stream_from` and `broadcast_*_to` keep working.

Pick the task, then read only the reference files that the task needs.

| Task | Read |
|---|---|
| Add AnyCable to an app, change the setup | `references/installation.md` |
| Put AnyCable in production | `references/deployment.md` |
| Run system tests against AnyCable | `references/testing.md` |
| Something does not work | `references/troubleshooting.md`, then `references/live-checks.md` |
| Build a real-time feature | `references/realtime-features.md` |
| Turbo Streams, Hotwire JS setup, broadcasts to others, the presence element | `references/hotwire.md` |
| Who is online, presence lists, presence from Rails | `references/presence.md` |
| Show different HTML to different users in a broadcast | `references/personalization.md` |

Documentation: <https://docs.anycable.io>. Use the docs for details. The reference files give the decisions and the short path.

## 1. Find out what the app has

Do this before you change anything:

1. Check `Gemfile.lock` for `anycable-rails`, `anycable-rails-core`, `anycable-thruster`, `turbo-rails`, `redis`, `nats-pure`.
2. Read `config/cable.yml`, `config/anycable.yml` and `anycable.toml` (if they exist).
3. List `app/channels/**/*_channel.rb`. Custom channels need RPC. Turbo-only apps do not.
4. Read `app/channels/application_cable/connection.rb`. Note the `identified_by` names and how `connect` finds the user.
5. Find the JS entry point. Note `@rails/actioncable`, `@hotwired/turbo-rails`, `@anycable/web`, `@anycable/turbo-stream`.
6. Check the deployment files: `Dockerfile`, `config/deploy.yml` (Kamal), `Procfile`, `fly.toml`, `render.yaml`.

## 2. Default recommendations

Use these defaults unless the app has a reason to do otherwise. Tell the user when you deviate.

- **Use the generator.** Run `bin/rails g anycable:setup`, then tune its output. Do not write the config by hand.
- **Ask how to run the server in development.** Recommend `Procfile.dev`, the Puma plugin, or a Docker service by the app setup (`references/installation.md` §8).
- **Avoid RPC when the app allows it.** Use JWT authentication and signed streams. Without RPC, the AnyCable server does not call Rails on connect or subscribe. That is faster and safer under load.
- **Use the AnyCable JS client** (`@anycable/web`) with the extended protocol `actioncable-v1-ext-json`. It reconnects with backoff, restores sessions, and supports reliable streams and presence.
- **With Hotwire, use `@anycable/turbo-stream`**, not `@hotwired/turbo-rails`. The `turbo-rails` package creates its own Action Cable consumer.
- **Use the `http` broadcast adapter** as the start. Switch to `redisx` or NATS only for a reason (see `references/installation.md`).
- **Keep one cable instance per page.** Create it in one module and import it everywhere.

## 3. Real-time feature checklist

Use this list every time you add a live feature:

1. Choose the transport: a signed stream (Turbo or `$pubsub`) or a channel. Use a channel only for client-to-server actions or server-side logic per subscription. See `references/realtime-features.md` §1.
2. Make broadcasts context-free. A broadcast has no `current_user`. Send the same payload to all subscribers and personalize on the client. See `references/personalization.md`.
3. Make updates idempotent. A client can get a message twice. Use stable DOM ids and `replace`/`update`, or check for duplicates.
4. Close the page-load gap with reliable streams and the history timestamp meta tag. See `references/realtime-features.md` §6.
5. Render broadcasts in jobs (`broadcast_*_later_to`) when the HTML is not trivial.
6. For ephemeral UI state (typing, cursors) use whispers. For "who is online" use presence. Do not store either in the database.
7. Test the feature: a broadcast assertion in a unit test, plus a system test against a real AnyCable server for the main flow (`references/testing.md`).

## 4. Do not

- Do not mount `ActionCable.server` in `routes.rb` when AnyCable serves WebSockets.
- Do not use instance variables to keep state between channel actions. Use `state_attr_accessor` or `params`. Channel objects do not live between calls.
- Do not use `periodically` timers or `stream_from` with a block. AnyCable does not support them.
- Do not put logic that must run in `Connection#connect` when you use JWT. With JWT, AnyCable does not call `connect`.
- Do not rely on `disconnect` or `unsubscribed` callbacks for business-critical state, for example an `online` column. AnyCable can skip or delay these calls. Use presence.
- Do not loop over users to broadcast to each user's stream. Broadcast once to a shared stream.
- Do not import `@hotwired/turbo-rails` and `@anycable/turbo-stream` together.
- Do not put secrets into code or `anycable.toml` for production. Use env vars or credentials.
- Do not suggest AnyCable Thruster for development, unless the app already uses it there.

## 5. Report

When you finish, tell the user:

- the RPC mode (none, HTTP, gRPC) and why;
- the authentication method (JWT or cookies);
- the broadcast adapter and the broker settings;
- the env vars that production needs (names only, never values);
- what you checked live (wsdirector, browser) and what you did not check.
