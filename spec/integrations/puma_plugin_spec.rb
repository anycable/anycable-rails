# frozen_string_literal: true

require "base_spec_helper"
require "tmpdir"
require "fileutils"

describe "Puma plugin" do
  let(:dir) { Dir.mktmpdir }
  let(:pidfile) { File.join(dir, "anycable.pid") }
  let(:puma_log) { File.join(dir, "puma.log") }

  let(:fake_server) do
    File.join(dir, "fake-anycable-go").tap do |path|
      File.write(path, <<~RUBY)
        #!#{Gem.ruby}
        trap("TERM") { exit }
        sleep
      RUBY
      File.chmod(0o755, path)
    end
  end

  let(:puma_config) do
    File.join(dir, "puma.rb").tap do |path|
      File.write(path, <<~RUBY)
        $LOAD_PATH.unshift #{File.join(PROJECT_ROOT, "lib").inspect}

        bind "tcp://127.0.0.1:0"
        workers 0
        threads 1, 1

        plugin :anycable
        anycable_command #{fake_server.inspect}
        anycable_pidfile #{pidfile.inspect}
      RUBY
    end
  end

  let(:rackup) do
    File.join(dir, "config.ru").tap do |path|
      File.write(path, %(run ->(_) { [200, {}, ["OK"]] }\n))
    end
  end

  let(:puma_pids) { [] }

  after do
    puma_pids.each do |pid|
      Process.kill(:KILL, pid)
      Process.wait(pid)
    rescue Errno::ESRCH, Errno::ECHILD
    end

    server_pid = File.read(pidfile).to_i if File.exist?(pidfile)
    Process.kill(:KILL, -server_pid) if server_pid&.positive?
  rescue Errno::ESRCH
  ensure
    FileUtils.rm_rf(dir)
  end

  def start_puma
    # Use a clean Bundler env: Puma re-execs itself on restart and needs a complete Bundler setup
    gemfile = Bundler.default_gemfile.to_s
    pid = Bundler.with_original_env do
      Process.spawn(
        {"BUNDLE_GEMFILE" => gemfile},
        "bundle", "exec", "puma", "-C", puma_config, rackup,
        chdir: dir, out: [puma_log, "a"], err: [:child, :out]
      )
    end
    puma_pids << pid
    pid
  end

  def wait_for(timeout: 10)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    until (result = yield)
      if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        raise "Timed out. Puma log:\n#{File.read(puma_log) if File.exist?(puma_log)}"
      end
      sleep 0.1
    end
    result
  end

  def log_matches(pattern)
    File.exist?(puma_log) ? File.read(puma_log).scan(pattern).size : 0
  end

  def server_pid
    wait_for { File.exist?(pidfile) && File.read(pidfile).to_i.then { |pid| pid.positive? && pid } }
  end

  def alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  it "starts the server after boot and stops it with Puma" do
    puma = start_puma

    pid = server_pid
    wait_for { log_matches(/Starting AnyCable server \(pid: #{pid}\)/) == 1 }
    expect(alive?(pid)).to be(true)

    Process.kill(:TERM, puma)
    Process.wait(puma)

    expect(alive?(pid)).to be(false)
    expect(File.exist?(pidfile)).to be(false)
  end

  it "keeps the server during a Puma restart" do
    puma = start_puma
    pid = server_pid
    wait_for { log_matches(/Starting AnyCable server/) == 1 }

    Process.kill(:USR2, puma)

    wait_for { log_matches(/Using the running AnyCable server \(pid: #{pid}\)/) == 1 }
    expect(alive?(pid)).to be(true)
    expect(log_matches(/Starting AnyCable server/)).to eq(1)

    Process.kill(:TERM, puma)
    Process.wait(puma)

    expect(alive?(pid)).to be(false)
  end

  it "stops the server left by a killed Puma" do
    puma = start_puma
    orphan = server_pid
    wait_for { log_matches(/Starting AnyCable server/) == 1 }

    Process.kill(:KILL, puma)
    Process.wait(puma)
    expect(alive?(orphan)).to be(true)

    start_puma

    wait_for { log_matches(/Stopping the orphaned AnyCable server \(pid: #{orphan}\)/) == 1 }
    wait_for { log_matches(/Starting AnyCable server/) == 2 }

    expect(alive?(orphan)).to be(false)
    expect(server_pid).not_to eq(orphan)
  end

  it "logs an error when the command is missing" do
    File.write(puma_config, File.read(puma_config).sub(fake_server.inspect, File.join(dir, "missing").inspect))

    start_puma

    wait_for { log_matches(/Failed to start AnyCable server/) == 1 }
    expect(File.exist?(pidfile)).to be(false)
  end
end
