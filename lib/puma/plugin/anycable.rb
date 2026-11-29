# frozen_string_literal: true

require "puma/plugin"
require "fileutils"
require "shellwords"

# Puma plugin to run AnyCable server together with Puma (for development).
#
# Usage (config/puma.rb):
#
#   plugin :anycable if ENV["ANYCABLE_IN_PUMA"]
#
#   # Optional settings (put them after the `plugin` call):
#   anycable_command "bin/anycable-go --port=8080"
#   anycable_log "log/anycable.log"
#   anycable_pidfile "tmp/pids/anycable.pid"
#
# The plugin starts the server after Puma boots and stops it when Puma stops.
# The server stays alive during Puma restarts (`tmp_restart`, `bin/rails restart`).
# A server left by a killed Puma process is stopped on the next start.
module Puma
  class DSL
    # The command to run AnyCable server (default: "bin/anycable-go")
    def anycable_command(command)
      @options[:anycable_command] = command
    end

    # The file to write AnyCable server output to (default: Puma output)
    def anycable_log(path)
      @options[:anycable_log] = path
    end

    # The file to keep AnyCable server PID in (default: "tmp/pids/anycable.pid")
    def anycable_pidfile(path)
      @options[:anycable_pidfile] = path
    end
  end
end

Puma::Plugin.create do
  attr_reader :log_writer, :options, :anycable_pid

  def start(launcher)
    @log_writer = launcher.log_writer
    @options = launcher.options

    events = launcher.events

    # Puma 7+ renamed on_* events to after_*
    if events.respond_to?(:after_booted)
      events.after_booted { start_anycable }
      events.after_stopped { stop_anycable }
    else
      events.on_booted { start_anycable }
      events.on_stopped { stop_anycable }
    end
  end

  private

  def start_anycable
    @anycable_pid = running_anycable_pid || spawn_anycable
    return unless anycable_pid

    waiter = Process.detach(anycable_pid)

    # Note: blocks added via `in_background` after boot never run, so we use a thread
    Thread.new { monitor_anycable(waiter) }
  end

  def spawn_anycable
    # Use a separate process group to control the shutdown order:
    # Ctrl-C must not reach the server before Puma stops.
    pid = Process.spawn(*command, pgroup: true, **output_options)

    # Puma resets ENV on restart, so we use a file to keep the PID between restarts
    FileUtils.mkdir_p(File.dirname(pidfile))
    File.write(pidfile, pid)

    log "* Starting AnyCable server (pid: #{pid})..."
    pid
  rescue SystemCallError => e
    log "! Failed to start AnyCable server (#{command.join(" ")}): #{e.message}"
    nil
  end

  # Returns the PID of the server started by this Puma process before a restart.
  # A server left by another (killed) Puma process is stopped.
  def running_anycable_pid
    pid = File.read(pidfile).to_i if File.exist?(pidfile)
    return unless pid&.positive?
    return unless anycable_process?(pid)

    # After a restart (re-exec), the server is still our child process
    if Process.waitpid(pid, Process::WNOHANG).nil?
      log "* Using the running AnyCable server (pid: #{pid})"
      pid
    end
  rescue Errno::ECHILD
    log "* Stopping the orphaned AnyCable server (pid: #{pid})..."
    terminate_group(pid)
    nil
  end

  def anycable_process?(pid)
    Process.getpgid(pid) == pid &&
      IO.popen(["ps", "-o", "command=", "-p", pid.to_s], &:read).include?(File.basename(command.first))
  rescue Errno::ESRCH, Errno::EPERM
    false
  end

  def monitor_anycable(waiter)
    status = waiter.value
    return if @stopping

    FileUtils.rm_f(pidfile)
    log "! AnyCable server has exited (#{status})"
  end

  def stop_anycable
    return unless anycable_pid

    @stopping = true
    log "* Stopping AnyCable server..."
    terminate_group(anycable_pid)
    FileUtils.rm_f(pidfile)
  end

  def terminate_group(pid)
    Process.kill(:TERM, -pid)
    Process.kill(:KILL, -pid) unless group_stopped?(pid)
  rescue Errno::ESRCH
  end

  def group_stopped?(pid)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + stop_timeout

    while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
      Process.kill(0, -pid)
      sleep 0.1
    end

    false
  rescue Errno::ESRCH
    true
  end

  def command
    @command ||= Shellwords.split(options.fetch(:anycable_command, "bin/anycable-go"))
  end

  def pidfile
    options.fetch(:anycable_pidfile, "tmp/pids/anycable.pid")
  end

  def output_options
    path = options[:anycable_log]
    return {} unless path

    {out: [path, "a"], err: [:child, :out]}
  end

  def stop_timeout
    10
  end

  def log(msg)
    log_writer.log(msg)
  rescue Errno::EIO, Errno::EPIPE, Errno::EBADF
  end
end
