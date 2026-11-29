# frozen_string_literal: true

require "spec_helper"
require_relative "../../../lib/generators/anycable/bin/bin_generator"

describe AnyCableRailsGenerators::BinGenerator, type: :generator do
  destination File.expand_path("../../../tmp/basic_rails_app", __dir__)

  let(:gen) { generator }
  let(:removed_files) { [] }

  before do
    prepare_destination

    FileUtils.cp_r File.expand_path("../../fixtures/basic_rails_app", __dir__),
      File.expand_path("../../../tmp", __dir__)

    FileUtils.rm(removed_files.map { |f| File.join(destination_root, f) }) if removed_files.any?
  end

  let(:default_opts) { [] }
  let(:opts) { [] }

  subject do
    run_generator default_opts + opts
    file("bin/anycable-go")
  end

  context "when .gitignore" do
    before do
      File.write(
        File.join(destination_root, ".gitignore"),
        <<~CODE
          tmp/
          *.log
        CODE
      )
    end

    it "creates bin/anycable-go" do
      is_expected.to exist
    end

    it "adds bin/dist to .gitignore" do
      subject
      expect(file(".gitignore")).to contain("bin/dist")
    end
  end

  context "without .gitignore" do
    it "creates bin/anycable-go" do
      is_expected.to exist
    end
  end

  it "replaces the shell process with the server" do
    is_expected.to contain(%(exec ./bin/dist/anycable-go "$@"))
    is_expected.to contain("if [ ! -x ./bin/dist/anycable-go ]; then")
  end

  context "when version is specified" do
    let(:gen) { generator(["--version=1.6.3"]) }

    it "creates bin/anycable-go with the specified version" do
      expect(gen).not_to receive(:fetch_release_tags)
      gen.invoke_all
      expect(file("bin/anycable-go")).to contain(%(version="1.6.3"))
    end
  end

  context "when a partial version is specified" do
    let(:gen) { generator(["--version=1.6"]) }
    let(:tags) { %w[v1.7.0 v1.6.22 v1.6.9 v1.6.10 v1.5.4 v1.6.23-rc.1] }

    before do
      allow(gen).to receive(:fetch_release_tags).with("anycable/anycable").and_return(tags)
    end

    it "uses the latest patch version" do
      silence_stream($stdout) { gen.invoke_all }
      expect(file("bin/anycable-go")).to contain(%(version="1.6.22"))
    end

    context "when releases are not available" do
      before do
        allow(gen).to receive(:fetch_release_tags).and_raise(SocketError)
      end

      it "uses the fallback version and warns" do
        out = capture(:stdout) { gen.invoke_all }
        expect(out).to include("Failed to find the latest AnyCable server release for 1.6. Using 1.6.22")
        expect(file("bin/anycable-go")).to contain(%(version="1.6.22"))
      end
    end

    context "when the fallback version doesn't match" do
      let(:gen) { generator(["--version=1.5"]) }

      before do
        allow(gen).to receive(:fetch_release_tags).with("anycable/anycable-go").and_return([])
      end

      it "uses the first patch version and warns" do
        out = capture(:stdout) { gen.invoke_all }
        expect(out).to include("Using 1.5.0")
        expect(file("bin/anycable-go")).to contain(%(version="1.5.0"))
      end
    end
  end
end
