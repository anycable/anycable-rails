# frozen_string_literal: true

module AnyCableRailsGenerators
  # Helpers to work with AnyCable server releases on GitHub
  module WithReleaseHelpers
    # The version to use when we cannot get the list of releases from GitHub
    FALLBACK_VERSION = "1.6.22"

    private

    def repository_name(version)
      return "anycable/anycable" if version == "latest"

      major, minor, = Gem::Version.new(version).segments
      if (major >= 1 && minor.to_i >= 6) || (major > 1)
        "anycable/anycable"
      else
        "anycable/anycable-go"
      end
    end

    # Returns the full version for a partial one (e.g., "1.6" -> "1.6.22").
    # Returns the version itself if it's already full.
    def resolve_version(version)
      segments = Gem::Version.new(version).segments
      return version if segments.size >= 3

      latest = latest_release_version(segments)
      return latest if latest

      fallback =
        if FALLBACK_VERSION.start_with?("#{segments.join(".")}.")
          FALLBACK_VERSION
        else
          (segments + [0] * (3 - segments.size)).join(".")
        end

      say_status :warn, "Failed to find the latest AnyCable server release for #{version}. Using #{fallback}", :yellow
      fallback
    end

    def latest_release_version(segments)
      prefix = segments.join(".")

      versions = fetch_release_tags(repository_name(prefix)).filter_map do |tag|
        version = tag.delete_prefix("v")
        next unless version.match?(/\A\d+\.\d+\.\d+\z/)
        next unless version.start_with?("#{prefix}.")

        Gem::Version.new(version)
      end

      versions.max&.to_s
    rescue => _e
      nil
    end

    # We use Git instead of GitHub API to avoid rate limits
    def fetch_release_tags(repo)
      output = IO.popen(
        ["git", "ls-remote", "--tags", "--refs", "https://github.com/#{repo}"],
        err: File::NULL, &:read
      )
      return [] unless $?.success?

      output.lines.map { _1.split("refs/tags/").last.strip }
    end
  end
end
