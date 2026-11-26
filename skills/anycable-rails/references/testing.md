# Testing AnyCable features

Summary: test broadcasts with the `test` adapter in unit tests. Run the main real-time flows in system tests against a real AnyCable server.

## 1. Unit tests: assert broadcasts

Keep `adapter: test` for the test environment in `config/cable.yml`. Assert what Rails broadcasts:

```ruby
# Action Cable (Minitest), ActionCable::TestHelper
assert_broadcasts("chat_1", 1) do
  message.save!
end

# RSpec
expect { message.save! }.to have_broadcasted_to("chat_1")

# turbo-rails (Minitest), Turbo::Broadcastable::TestHelper
assert_turbo_stream_broadcasts [chat, :messages] do
  message.save!
end
```

These tests do not check AnyCable. They check that Rails sends the right payload to the right stream.

Channel unit tests (`ActionCable::Channel::TestCase`, RSpec `type: :channel`) also run without AnyCable.

## 2. System tests against a real AnyCable server

Run a real server in system tests for these cases:

- the app uses AnyCable-only features: JWT, signed streams without RPC, whispers, presence, reliable streams;
- you change the AnyCable setup and want a regression test.

Two parts are common to all setups:

```ruby
# config/environments/test.rb
Rails.application.configure do
  config.action_cable.mount_path = nil

  config.after_initialize do
    # Point the client to the AnyCable server (set websocket_url in anycable.yml)
    config.action_cable.url = ActionCable.server.config.url = AnyCable.config.websocket_url

    # Keep the test adapter (for assertions) and also send broadcasts to AnyCable
    AnyCable::Rails.extend_adapter!(ActionCable.server.pubsub)
  end
end
```

```yaml
# config/anycable.yml
test:
  <<: *default
  secret: "test"
  broadcast_adapter: http
```

Then start the server.

### AnyCable Thruster as the Capybara server

This setup supports no RPC and HTTP RPC. If the app uses gRPC in production, use HTTP RPC in tests.

Thruster starts Puma and the AnyCable server together. Use `capybara-thruster` (<https://github.com/evilmartians/capybara-thruster>).

```ruby
# Gemfile
group :test do
  gem "anycable-thruster"
  gem "capybara-thruster"
end
```

```ruby
# test/application_system_test_case.rb or spec/support/capybara.rb
Capybara.server_port = 3002
Capybara.server = :thruster, {
  debug: ENV["DEBUG"] == "1",
  env: {
    "ANYCABLE_SECRET" => "test",
    "ANYCABLE_BROADCAST_ADAPTER" => "http",
    "ANYCABLE_HTTP_BROADCAST_PORT" => "8090",
    "ANYCABLE_TURBO_STREAMS" => "true",
    # none mode:
    "ANYCABLE_NORPC" => "true"
    # HTTP RPC instead (Puma listens on the next port behind Thruster):
    # "ANYCABLE_RPC_HOST" => "http://localhost:3003/_anycable"
  }
}
```

Match the Rails side:

```yaml
# config/anycable.yml
test:
  <<: *default
  secret: "test"
  broadcast_adapter: http
  websocket_url: "ws://localhost:3002/cable"
  http_broadcast_url: "http://localhost:8090/_broadcast"
  # HTTP RPC only:
  # http_rpc_mount_path: "/_anycable"
```

Set `http_broadcast_url` explicitly. With a secret, the default URL points to port 8080. The test server listens on 8090.

Example app: <https://github.com/anycable/anycasts_demo> (`spec/system/support/capybara_setup.rb`).

## 3. Write the system test

- Use two sessions to check that one user sees the change of another:

  ```ruby
  test "message appears for another user" do
    using_session(:bob) do
      sign_in users(:bob)
      visit chat_path(chats(:general))
    end

    sign_in users(:alice)
    visit chat_path(chats(:general))
    fill_in "message_body", with: "Hello"
    click_on "Send"

    using_session(:bob) do
      assert_text "Hello"
    end
  end
  ```

- Wait for the subscription before you trigger a change. A Turbo stream source sets the `connected` attribute when it subscribes (`@anycable/turbo-stream`). Check it first:

  ```ruby
  assert_selector "turbo-cable-stream-source[connected]", visible: :all
  ```

- Keep `Capybara.default_max_wait_time` at 2 s or more. Broadcasts are asynchronous.
- On failure, run with `DEBUG=1` or set `ANYCABLE_DEBUG=1`, and read the server log.

## 4. Command-line checks

For quick checks without a browser, use wsdirector. See `live-checks.md`.
