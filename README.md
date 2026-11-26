[![Gem Version](https://badge.fury.io/rb/anycable.svg)](https://rubygems.org/gems/anycable)
[![Build](https://github.com/anycable/anycable-rails/workflows/Build/badge.svg)](https://github.com/anycable/anycable-rails/actions)
[![Documentation](https://img.shields.io/badge/docs-link-brightgreen.svg)](https://docs.anycable.io/rails/getting_started)

# AnyCable SDK for Ruby on Rails

<img align="right" height="150" width="129"
     title="AnyCable logo" src="https://docs.anycable.io/assets/images/logo.svg">

[AnyCable](https://github.com/anycable/anycable) is an open-source language-agnostic realtime server for reliable two-way communication over WebSockets and SSE.
This repository contains code for AnyCable Rails SKD that allows you to use AnyCable as a drop-in replacement for Action Cable.

🌐 [Website](https://anycable.io) · 📚 [Documentation](https://docs.anycable.io/rails/getting_started) · 💾 [Example Rails Application](https://github.com/anycable/anycable_rails_demo)

## Quick Start

Add `anycable-rails` gem to your Gemfile:

```ruby
gem "anycable-rails"
```

Then run our interactive setup command:

```sh
bundle exec rails g anycable:setup
```

Learn more [here](https://docs.anycable.io/rails/getting_started).

## Agent skills

The gem ships a skill for coding agents in `skills/anycable-rails`. The skill helps agents install and configure AnyCable, troubleshoot connections and broadcasts, and build real-time features. It follows the [skills.sh](https://www.skills.sh) layout, so it works with any agent that reads `SKILL.md`.

With [Rails Hyperdrive](https://github.com/rails-hyperdrive/rails-hyperdrive), the skill installs automatically: run `bin/rails hyperdrive:init` the first time, then `bundle install` or `bin/rails hyperdrive:sync` puts it into `.claude/skills/anycable-rails`.

Without Rails Hyperdrive, install it from the repository with the [skills.sh](https://www.skills.sh) CLI, or copy `skills/anycable-rails` into your agent's skills directory:

```sh
npx skills add anycable/anycable-rails
```

## Contributing

Bug reports and pull requests are welcome on GitHub at [https://github.com/anycable/anycable-rails](https://github.com/anycable/anycable-rails).

## License

The gem is available as open source under the terms of the [MIT License](http://opensource.org/licenses/MIT).

## Security Contact

To report a security vulnerability, please contact us at `anycable@evilmartians.com`. We will coordinate the fix and disclosure.
