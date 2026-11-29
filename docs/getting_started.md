# AnyCable on Rails

AnyCable can be used as a drop-in replacement for Action Cable in Rails applications. It supports most Action Cable features (see [Compatibility](./compatibility.md) for more) and can be used with any Action Cable client. Moreover, AnyCable brings additional power-ups for your real-time features, such as [streams history support](../anycable-go/reliable_streams.md) and [API extensions](./extensions.md).

> See also the [demo](https://github.com/anycable/anycable_rails_demo/pull/2) of migrating from Action Cable to AnyCable.

## Requirements

- Ruby >= 2.7
- Rails >= 7.0

AnyCable Rails also works with [actioncable-next](https://github.com/anycable/actioncable-next). No extra configuration is required: AnyCable Rails detects it automatically.

See also requirements for [broadcast adapters](../ruby/broadcast_adapters.md) (You can start with HTTP to avoid additional dependencies).

## Installation

RPC is how AnyCable server calls your Rails application to authenticate connections and execute channels code. Choose the mode first, since it defines which gem to install:

- **No RPC** (standalone mode): your application only uses Turbo Streams or [signed streams](../anycable-go/signed_streams.md) and has no custom channels. Connections are authenticated via [JWT](./authentication.md#jwt-authentication). This is the fastest and the simplest setup—we recommend it whenever possible.
- **HTTP RPC**: you have custom channels, and you can only run a single web service (Heroku, Render, AnyCable+, etc.). AnyCable server calls your Rails application via HTTP (see [HTTP RPC](../ruby/http_rpc.md)).
- **gRPC**: you have custom channels, and you can run a separate RPC process (`bundle exec anycable`). This is the most performant option for channels-heavy applications.

Consider replacing simple channels with signed streams and [whispers](./extensions.md#whispering) to go RPC-less. Keep in mind that with JWT, `Connection#connect` is not called (see [authentication](./authentication.md#jwt-authentication)).

Read more about different RPC modes [here](../anycable-go/rpc.md).

Then, add AnyCable Rails gem to your Gemfile:

```ruby
# If you plan to use gRPC
gem "anycable-rails", "~> 1.6"

# If you plan to use HTTP RPC or no RPC at all
gem "anycable-rails-core", "~> 1.6"
```

Finally, run the interactive configuration wizard via Rails generators:

```sh
bin/rails g anycable:setup
```

The command above asks you a few questions to configure AnyCable for your application. Want more control? Check out the [manual setup section](#manual-setup) below.

### Agent skills

AnyCable Rails ships a skill for coding agents: [`skills/anycable-rails`](https://github.com/anycable/anycable-rails/tree/master/skills/anycable-rails). It follows the [skills.sh](https://www.skills.sh) layout, so it works with any agent that reads `SKILL.md`. The skill helps agents to:

- install and configure AnyCable (RPC mode, JWT, signed streams, the JS client);
- deploy AnyCable (AnyCable Thruster, Kamal, Docker, Heroku, Fly, AnyCable+);
- troubleshoot connections and broadcasts, including live checks with [wsdirector](https://github.com/palkan/wsdirector);
- build real-time features: Turbo Streams, whispers, presence, broadcasts to others, personalized broadcasts.

With [Rails Hyperdrive](https://github.com/rails-hyperdrive/rails-hyperdrive), the skill installs automatically. Run `bin/rails hyperdrive:init` once. Then `bundle install` or `bin/rails hyperdrive:sync` puts the skill into `.claude/skills/anycable-rails`.

Without Rails Hyperdrive, install the skill from the repository with the skills.sh CLI:

```sh
npx skills add anycable/anycable-rails
```

Or copy `skills/anycable-rails` into your agent's skills directory.

## Configuration

AnyCable Rails uses [Anyway Config][] for configuration. Thus, you can store configuration parameters whenever you want: YAML files, credentials, environment variables, whatever.

We recommend keeping non-sensitive and _stable_ parameters in `config/anycable.yml`, e.g., broadcast adapter, default JWT TTL, etc.

For secrets (`secret`, `broadcast_key`, etc.), we recommend using Rails credentials.

The most important configuration settings are:

- **secret**: a common secret used to secure AnyCable features (signed streams, JWT, etc.). Make sure the value is the same for your Rails application and AnyCable server.

- **broadcast_adapter**: defines how to deliver broadcast messages from the Rails application to AnyCable server (so it can transmit them to connected clients). See [broadcasting docs](../ruby/broadcast_adapters.md) for available options and their configuration.

See AnyCable Ruby [configuration](../ruby/configuration.md) for more information.

### Forgery protection

AnyCable respects [Action Cable configuration](https://guides.rubyonrails.org/action_cable_overview.html#allowed-request-origins) regarding forgery protection if and only if `ORIGIN` header is proxied by AnyCable server, i.e.:

```sh
anycable-go --headers=cookie,origin --port=8080
```

However, we recommend performing the origin check at the AnyCable server side (via the `--allowed_origins` option). See [AnyCable configuration](../anycable-go/configuration.md).

## Manual setup

### Prerequisites

Make sure you have `require "action_cable/engine"` or `require "rails/all"` in your `config/application.rb` (AnyCable relies Action Cable abstractions).

### Development

First, activate AnyCable in your Rails application by specifying it as an adapter for Action Cable:

```yml
# config/cable.yml
development:
  adapter: any_cable
  # ...
```

Then, create `config/anycable.yml` with basic AnyCable configuration:

```yml
# config/anycable.yml
development:
  secret: "anycable-local-secret"
  broadcast_adapter: http
  websocket_url: ws://localhost:8080/cable
  # When using HTTP RPC
  # http_rpc_mount_path: "/_anycable"
```

If you use Hotwire, make Turbo sign streams with the AnyCable secret:

```ruby
# config/application.rb
config.turbo.signed_stream_verifier_key = AnyCable.config.secret
```

Install [AnyCable server](#server-installation) and add the following commands to your `Procfile.dev` file\*:

```sh
web: bin/rails s
# ...
# Without RPC (add --turbo_streams for Hotwire)
ws: bin/anycable-go --port=8080 --secret=anycable-local-secret --norpc
# When using HTTP RPC
# ws: bin/anycable-go --port=8080 --secret=anycable-local-secret --rpc_host=http://localhost:3000/_anycable
# When using gRPC
# ws: bin/anycable-go --port=8080 --secret=anycable-local-secret
# rpc: bundle exec anycable
```

You can also keep the server settings in the `anycable.toml` file (the setup generator creates it for you).

Now, run your application via your process manager (or `bin/dev`, if any). You are AnyCable-ready!

\* If you don't have a process manager yet, we recommend using [Overmind][]. [Foreman][] works, too.

#### Using Puma plugin

If your application doesn't use a `Procfile.dev` (e.g., `bin/dev` just runs `bin/rails server`), you can run AnyCable server via the Puma plugin instead. Add the following to your `config/puma.rb`:

```ruby
# config/puma.rb
plugin :anycable if ENV["ANYCABLE_IN_PUMA"]

# Optional settings (must go after the `plugin` call)
# anycable_command "bin/anycable-go"        # the command to run the server
# anycable_log "log/anycable.log"           # write the server output to a file (default: Puma output)
# anycable_pidfile "tmp/pids/anycable.pid"  # keep the server PID between Puma restarts
```

Then, run your Rails server with the `ANYCABLE_IN_PUMA=1` env var (or set it in your `bin/dev`):

```ruby
#!/usr/bin/env ruby
# bin/dev
ENV["ANYCABLE_IN_PUMA"] ||= "1"

exec "./bin/rails", "server", *ARGV
```

The plugin starts AnyCable server (`bin/anycable-go` by default) after Puma boots and stops it when Puma stops. The server keeps running during Puma restarts (e.g., `bin/rails restart`). The plugin doesn't run the gRPC server, so use a process manager if you use gRPC.

**NOTE:** If you use Solid Queue Puma plugin, put `plugin :anycable` before `plugin :solid_queue`.

The setup generator can configure the plugin for you: `bin/rails g anycable:setup --development=puma`.

#### Using Docker Compose

If you develop in Docker, add AnyCable server as a separate service. Mount the `anycable.toml` file and only override the Docker-specific settings via env vars:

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
      # When using HTTP RPC
      # ANYCABLE_RPC_HOST: http://rails:3000/_anycable
```

**NOTE:** When the secret is set, AnyCable server accepts broadcasts on the main port (8080).

**IMPORTANT**: Despite AnyCable providing multiple RPC modes, we recommend having similar development and production setups. Thus, if you use gRPC in production, use it in development, too.

### Production

> The quickest way to get AnyCable server for production usage is to use our managed (and free) solution: [plus.anycable.io](https://plus.anycable.io)

Whenever you're ready to push your AnyCable-backed Rails application to production (or staging), make sure your application is configured the right way:

- Configure Action Cable adapter for production:

  ```yml
  # config/cable.yml
  production:
    adapter: any_cable
    # ...
  ```

- Provide AnyCable WebSocket URL via the `ANYCABLE_WEBSOCKET_URL` environment variable.

  Alternatively, you can use Rails credentials or YAML configuration.

  **IMPORTANT:** The URL configuration is used by the `#action_cable_meta_tag` and `#action_cable_with_jwt_meta_tag` helpers. Make sure you have one of them in your HTML layout.

- Make sure you configured secrets obtained from your AnyCable server (`secret`, `broadcast_key`, etc.)

- When using gRPC server, make sure you have a corresponding new process added to your deployment.

Check out our [deployment guides](../deployment) to learn more about your deployment methods and AnyCable.

## Server installation

For your convenience, we provide a binstub (`bin/anycable-go`) which automatically downloads an AnyCable server binary (and caches it) and launches it. Run the following command to add it to your project:

```sh
$ bundle exec rails g anycable:bin --version=1.6

...
```

We recommend pinning the server version. A partial version (e.g., `1.6`) is resolved to the latest patch release (e.g., `1.6.22`).

**NOTE:** We do not recommend using [AnyCable Thruster](https://github.com/anycable/thruster) in development: it runs Puma as a child process, which makes debugging harder.

You can also install AnyCable server yourself using one of the [multiple ways](../anycable-go/getting_started.md#installation).

## Testing with AnyCable

Unit tests (channels, broadcasts) work with the `test` Action Cable adapter—no AnyCable server is required. For system tests, you may want to run a real AnyCable server: for example, when you use JWT, signed streams without RPC, whispers, presence, or reliable streams.

### AnyCable Thruster (no RPC or HTTP RPC)

If you use [AnyCable Thruster](https://github.com/anycable/thruster), you can use it as a Capybara server via [capybara-thruster](https://github.com/evilmartians/capybara-thruster). Thruster starts both Puma and AnyCable server:

```ruby
# Gemfile
group :test do
  gem "anycable-thruster"
  gem "capybara-thruster"
end
```

```ruby
# spec/support/capybara.rb or test/application_system_test_case.rb
Capybara.server_port = 3002
Capybara.server = :thruster, {
  env: {
    "ANYCABLE_SECRET" => "test",
    "ANYCABLE_BROADCAST_ADAPTER" => "http",
    "ANYCABLE_HTTP_BROADCAST_PORT" => "8090",
    "ANYCABLE_TURBO_STREAMS" => "true",
    "ANYCABLE_NORPC" => "true"
    # When using HTTP RPC (Puma listens on the next port behind Thruster):
    # "ANYCABLE_RPC_HOST" => "http://localhost:3003/_anycable"
  }
}
```

```yml
# config/anycable.yml
test:
  secret: "test"
  broadcast_adapter: http
  websocket_url: "ws://localhost:3002/cable"
  # Must be set explicitly: with a secret, the default URL uses port 8080
  http_broadcast_url: "http://localhost:8090/_broadcast"
```

See also the [example application](https://github.com/anycable/anycasts_demo) (`spec/system/support/capybara_setup.rb`).

### gRPC

If you'd like to run AnyCable gRPC server in tests, we recommend to start it only when necessary (i.e., when dependent tests are executed) and use the embedded mode. You can also run AnyCable server automatically when starting a gRPC server.

That's how we do it with RSpec:

```ruby
# spec/support/anycable_setup.rb
RSpec.configure do |config|
  cli = nil

  config.before(:suite) do
    examples = RSpec.world.filtered_examples.values.flatten
    has_no_system_tests = examples.none? { |example| example.metadata[:type] == :system }

    # Only start RPC server if system tests are included into the run
    next if has_no_system_tests

    require "anycable/cli"

    $stdout.puts "\n⚡️  Starting AnyCable RPC server...\n"
    AnyCable::CLI.embed!(%w[--server-command=bin/anycable-go])
  end
end
```

### Using the test adapter with AnyCable

To use `:test` Action Cable adapter (and its assertions) along with AnyCable, you can extend it in the configuration:

```rb
# config/environments/test.rb
Rails.application.configure do
  config.after_initialize do
    # Don't forget to configure URL in your anycable.yml or via ANYCABLE_WEBSOCKET_URL
    config.action_cable.url = ActionCable.server.config.url = AnyCable.config.websocket_url

    # Make test adapter AnyCable-compatible
    AnyCable::Rails.extend_adapter!(ActionCable.server.pubsub)
  end

  # ...
end
```

## Troubleshooting

Something doesn't work? Check out the [troubleshooting guide](../troubleshooting.md).

## Gradually migrating from Action Cable

It's possible to run AnyCable along with Action Cable, so you can still serve legacy connections (or perform gradual roll-out, A/B testing, etc.). A common use-case is switching from Action Cable to AnyCable while updating the WebSocket URL (e.g., when you have no control over a load balancer or ingress, so you can't just switch `/cable` traffic to a different service).

To achieve a smooth migration, you need to accomplish the following steps:

- Continue using your current pub/sub adapter for Action Cable (say, `redis`) but extend it with AnyCable broadcasting capabilities by adding the following code:

  ```ruby
  # config/initializers/anycable.rb
  AnyCable::Rails.extend_adapter!(ActionCable.server.pubsub) unless AnyCable::Rails.enabled?
  ```

- You can also add AnyCable JWT support to Action Cable. See [authentication docs](./authentication.md#jwt-authentication).

That's it! Now you can serve Action Cable clients via both `ws://<rails>/cable` and `ws://<anycable>/cable`, and they should be able to communicate with each other.

**NOTE:** If you use `graphql-anycable`, things become more complicated. You will need to schemas with different subscriptions providers and a similar dual adapter to support both _cables_.

[Overmind]: https://github.com/DarthSim/overmind
[Foreman]: https://github.com/ddollar/foreman
[Anyway Config]: https://github.com/palkan/anyway_config
