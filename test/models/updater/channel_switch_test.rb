require "test_helper"
require "open3"

# `diaberry-update --channel` and Profile → About (SPEC §13.4). About names the
# channel from storage/updater/status.json alone, and only a full update run
# used to write that file, so an operator who moved to Stable kept reading
# "Edge version" until the next nightly run. The switch now retags the file
# itself. This runs the real script/update with a fake `docker` on PATH (one
# that "execs" into a scratch directory standing in for the container) and
# reads the result back through the real Updater::Status.
class Updater::ChannelSwitchTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("script/update").to_s

  FAKE_DOCKER = <<~'SH'.freeze
    #!/bin/bash
    # Only `docker exec [-i] diaberry <cmd…>`, run inside the fake container root.
    [ -z "${FAKE_DOCKER_DOWN:-}" ] || exit 1
    [ "$1" = exec ] || exit 1
    shift
    [ "$1" != "-i" ] || shift
    [ "$1" = diaberry ] || exit 1
    shift
    cd "$FAKE_CONTAINER_ROOT" && exec "$@"
  SH

  test "moving to stable names Stable at once, keeping what the last run said" do
    with_install(channel: "edge", status: status_json(channel: "edge")) do |env|
      out, ok = switch_to("stable", env)

      assert ok, out
      assert_equal "stable", configured_channel(env)
      assert_equal "Stable version", edition(env)
      kept = JSON.parse(File.read(env[:status_path]))
      assert_equal "up_to_date", kept["result"]
      assert_equal "2.1.0", kept["running_version"]
      assert_equal "2026-11-18T04:12:00Z", kept["checked_at"]
    end
  end

  test "moving to edge names Edge at once" do
    with_install(channel: "stable", status: status_json(channel: "stable")) do |env|
      out, ok = switch_to("edge", env)

      assert ok, out
      assert_equal "edge", configured_channel(env)
      assert_equal "Edge version", edition(env)
    end
  end

  test "a status file from an updater older than the channel field gets one" do
    legacy = '{"checked_at":"2026-08-01T04:00:00Z","running_version":"2.0.0","result":"up_to_date","detail":"","updated_epoch":0}'
    with_install(channel: "stable", status: legacy) do |env|
      out, ok = switch_to("edge", env)

      assert ok, out
      assert_equal "Edge version", edition(env)
      assert_equal "up_to_date", JSON.parse(File.read(env[:status_path]))["result"]
    end
  end

  test "no status file yet: the config switches and nothing is invented" do
    with_install(channel: "stable", status: nil) do |env|
      out, ok = switch_to("edge", env)

      assert ok, out
      assert_equal "edge", configured_channel(env)
      assert_not File.exist?(env[:status_path]), "a switch must not stand in for an update run"
      assert_equal Updater::Status::DEV, edition(env)
    end
  end

  test "a container that is not running does not fail the switch" do
    with_install(channel: "edge", status: status_json(channel: "edge")) do |env|
      out, ok = switch_to("stable", env, "FAKE_DOCKER_DOWN" => "1")

      assert ok, out
      assert_equal "stable", configured_channel(env)
      assert_equal "Edge version", edition(env), "the file is the next run's to rewrite"
    end
  end

  test "anything but stable or edge is refused and touches nothing" do
    with_install(channel: "edge", status: status_json(channel: "edge")) do |env|
      before = File.read(env[:status_path])
      out, ok = switch_to('x/"; touch pwned; "', env)

      assert_not ok
      assert_includes out, "Channels are stable or edge"
      assert_equal "edge", configured_channel(env)
      assert_equal before, File.read(env[:status_path])
      assert_not File.exist?(File.join(env[:home], "pwned"))
    end
  end

  private
    def status_json(channel:)
      { checked_at: "2026-11-18T04:12:00Z", running_version: "2.1.0", channel: channel,
        result: "up_to_date", detail: "", updated_epoch: 0 }.to_json
    end

    # A fake HOME holding install.conf, a fake container root, and the fake
    # docker. The script looks in /etc/diaberry first; on a machine with a real
    # install that would be the one switched, so step aside.
    def with_install(channel:, status:)
      skip "a real install lives in /etc/diaberry" if File.exist?("/etc/diaberry/install.conf")

      Dir.mktmpdir do |dir|
        conf_dir = File.join(dir, "home/.config/diaberry")
        root = File.join(dir, "container")
        bin = File.join(dir, "bin")
        FileUtils.mkdir_p [ conf_dir, File.join(root, "storage/updater"), bin ]
        File.write(File.join(conf_dir, "install.conf"), <<~CONF)
          DIABERRY_IMAGE="ghcr.io/example/diaberry"
          DIABERRY_CHANNEL="#{channel}"
          DIABERRY_RUN_ARGS="-p 3000:3000"
          DIABERRY_ENV_FILE="/dev/null"
        CONF
        File.write(File.join(bin, "docker"), FAKE_DOCKER)
        FileUtils.chmod 0o755, File.join(bin, "docker")
        status_path = File.join(root, "storage/updater/status.json")
        File.write(status_path, status + "\n") if status

        yield conf: File.join(conf_dir, "install.conf"), home: File.join(dir, "home"),
              root: root, bin: bin, status_path: status_path
      end
    end

    def switch_to(channel, env, extra = {})
      vars = { "HOME" => env[:home], "PATH" => "#{env[:bin]}:#{ENV['PATH']}",
               "FAKE_CONTAINER_ROOT" => env[:root] }.merge(extra)
      out, status = Open3.capture2e(vars, "bash", SCRIPT, "--channel", channel)
      [ out, status.success? ]
    end

    def configured_channel(env)
      File.read(env[:conf])[/^DIABERRY_CHANNEL="([^"]*)"/, 1]
    end

    def edition(env)
      Updater::Status.read(root: Pathname.new(File.join(env[:root], "storage"))).edition
    end
end
