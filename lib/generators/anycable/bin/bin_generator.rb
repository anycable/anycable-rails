# frozen_string_literal: true

require "generators/anycable/with_release_helpers"

module AnyCableRailsGenerators
  # Generates bin/anycable-go binstub
  class BinGenerator < ::Rails::Generators::Base
    namespace "anycable:bin"

    include WithReleaseHelpers

    source_root File.expand_path("templates", __dir__)

    class_option :version,
      type: :string,
      desc: "Specify AnyCable server version (defaults to latest release)",
      default: "latest"

    def generate_bin
      inside("bin") do
        template "anycable-go"
        chmod "anycable-go", 0755, verbose: false # rubocop:disable Style/NumericLiteralPrefix
      end

      in_root do
        next unless File.file?(".gitignore")

        ignores = File.read(".gitignore").lines

        if ignores.none? { |line| line.match?(/^bin\/dist$/) }
          append_file ".gitignore", "bin/dist\n"
        end
      end

      true
    end

    private

    def anycable_go_version
      @anycable_go_version ||= normalize_version(options[:version]) || "latest"
    end

    def normalize_version(version)
      return unless version
      return if version.chomp == "latest"

      # We need a full version for bin/anycable-go script:
      # a partial one (e.g., "1.6") resolves to the latest patch release
      resolve_version(version)
    end
  end
end
