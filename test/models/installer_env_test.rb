require "test_helper"
require "open3"

# What script/install writes into the env file (SPEC §13.1), and what it keeps
# from the one that was already there. `write_env` rewrites the whole file on
# every run and used to keep two lines only, SECRET_KEY_BASE and BACKUP_PUBKEY,
# so a person who had added DIABERRY_LOW_MEMORY=1 (the one-process layout for a
# small machine, SPEC §12) would have lost it the next time they ran the
# installer. This runs the function itself: it is cut out of the real script,
# so the test cannot drift from it, and run in a shell with just enough around
# it to stand in for the installer's own variables.
class InstallerEnvTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("script/install").to_s

  # `write_env`, from its first line to the closing brace at column 0.
  FUNCTION = File.read(SCRIPT)[/^write_env\(\) \{\n.*?^\}\n/m].freeze

  HARNESS = <<~'SH'.freeze
    set -euo pipefail
    OK="*"
    step() { :; }
    ENV_WHERE="the env file"
    MODE="${TEST_MODE:-local}"
    ORIGIN="http://localhost:3000"
    DOMAIN="diaberry.example.com"
    IMAGE="example/diaberry"
    CHANNEL=stable
    VOLUME=diaberry_storage
    RUN_ARGS="-p 127.0.0.1:3000:80"
    ERRLOG=/dev/null
    ALLOW_UNSIGNED="${TEST_ALLOW_UNSIGNED:-false}"
    LIGHT_MODE="${TEST_LIGHT_MODE:-}"
    image_ref() { echo "$IMAGE:latest"; }
  SH

  # What a first install of this version writes, in localhost mode.
  PLAIN = <<~ENV
    SECRET_KEY_BASE=abc123
    APP_ORIGIN=http://localhost:3000
    SOLID_QUEUE_IN_PUMA=true
    WEB_CONCURRENCY=1
    RAILS_MAX_THREADS=5
  ENV

  test "the function was found in the script" do
    assert FUNCTION, "write_env was not found where this test looks for it"
    assert_includes FUNCTION, "ENV_FILE"
  end

  test "a first install writes the shipped layout and nothing about low memory" do
    run_write_env(before: nil) do |after|
      assert_match(/\ASECRET_KEY_BASE=\h+\n/, after)
      assert_equal PLAIN.lines.drop(1), after.lines.drop(1)
      assert_no_match(/LOW_MEMORY/, after)
    end
  end

  test "a re-run without the setting leaves the file exactly as a first install writes it" do
    run_write_env(before: PLAIN) do |after|
      assert_equal PLAIN, after
    end
  end

  test "a re-run keeps DIABERRY_LOW_MEMORY the way the person wrote it" do
    run_write_env(before: "#{PLAIN}DIABERRY_LOW_MEMORY=1\n") do |after|
      assert_equal "#{PLAIN}DIABERRY_LOW_MEMORY=1\n", after
    end
  end

  test "a value that means off is kept as written, and is still off" do
    run_write_env(before: "#{PLAIN}DIABERRY_LOW_MEMORY=0\n") do |after|
      assert_equal "#{PLAIN}DIABERRY_LOW_MEMORY=0\n", after
    end
  end

  test "the setting is kept next to the other lines the installer keeps, in every mode" do
    before = "#{PLAIN}BACKUP_PUBKEY=age1xyz\nDIABERRY_LOW_MEMORY=true\n"
    { "local" => nil, "public" => "TLS_DOMAIN=diaberry.example.com", "tailscale" => "DIABERRY_GATED_SETUP=false" }.each do |mode, extra|
      run_write_env(before: before, mode: mode) do |after|
        assert_includes after, "BACKUP_PUBKEY=age1xyz\n", mode
        assert_includes after, "DIABERRY_LOW_MEMORY=true\n", mode
        assert_includes after, "#{extra}\n", mode if extra
        assert_equal 1, after.scan(/^DIABERRY_LOW_MEMORY=/).size, "once, not once per run (#{mode})"
      end
    end
  end

  # A post-quantum recipient is 1,959 characters (SPEC §13.3), thirty times the
  # classical one. The installer reads it back with sed and writes it with echo,
  # on every run, and it must come out as it went in.
  test "a post-quantum key, a line of nearly two thousand characters, is kept whole" do
    key = "age1pq1#{"qpzry9x8gf2tvdw0s3jn54khce6mua7l" * 61}"
    before = "#{PLAIN}BACKUP_PUBKEY=#{key}\nDIABERRY_LOW_MEMORY=1\n"

    assert_equal 1959, key.size
    run_write_env(before: before, times: 3) do |after|
      assert_equal 1, after.scan(/^BACKUP_PUBKEY=/).size
      assert_includes after, "BACKUP_PUBKEY=#{key}\n"
      assert_equal "#{PLAIN}BACKUP_PUBKEY=#{key}\nDIABERRY_LOW_MEMORY=1\n", after
    end
  end

  test "running it twice does not stack the line up" do
    run_write_env(before: "#{PLAIN}DIABERRY_LOW_MEMORY=1\n", times: 3) do |after|
      assert_equal 1, after.scan(/^DIABERRY_LOW_MEMORY=/).size
    end
  end

  # The updater sources install.conf every night, so an opt-out the installer was
  # given has to be in it (SPEC §13.5); and a plain install has no such line.
  test "install.conf records an opt-out from the seal, and only when it was asked for" do
    run_write_env(before: nil, allow_unsigned: true) do |_after, path|
      assert_includes File.read(File.join(File.dirname(path), "install.conf")), %(DIABERRY_ALLOW_UNSIGNED="1"\n)
    end
    run_write_env(before: nil) do |_after, path|
      assert_no_match(/ALLOW_UNSIGNED/, File.read(File.join(File.dirname(path), "install.conf")))
    end
  end

  # The installer now asks a small machine (SPEC §13.1, ask_light_mode) and
  # hands the answer over as LIGHT_MODE=1; this is what write_env does with it.
  test "the lighter mode, when chosen, is written as one plain line and nothing else moves" do
    run_write_env(before: nil, light_mode: true) do |after|
      assert_equal PLAIN.lines.drop(1) + [ "DIABERRY_LOW_MEMORY=1\n" ], after.lines.drop(1)
    end
  end

  test "a line already in the file wins over the answer, in either direction" do
    run_write_env(before: "#{PLAIN}DIABERRY_LOW_MEMORY=0\n", light_mode: true) do |after|
      assert_equal "#{PLAIN}DIABERRY_LOW_MEMORY=0\n", after
    end
  end

  test "choosing it, then running again, does not stack the line up" do
    run_write_env(before: nil, light_mode: true, times: 3) do |after|
      assert_equal 1, after.scan(/^DIABERRY_LOW_MEMORY=/).size
    end
  end

  test "the file stays readable by its owner only" do
    run_write_env(before: PLAIN) do |_after, path|
      assert_equal "600", format("%o", File.stat(path).mode & 0o777)
    end
  end

  private

  # Runs write_env `times` times over a scratch env file holding `before`, and
  # yields what it holds afterwards (and where it is).
  def run_write_env(before:, mode: "local", times: 1, allow_unsigned: false, light_mode: false)
    Dir.mktmpdir("diaberry-install") do |dir|
      path = File.join(dir, "env")
      File.write(path, before) if before
      script = <<~SH
        #{HARNESS}
        CONF_DIR="#{dir}"
        ENV_FILE="#{path}"
        CONF_FILE="#{dir}/install.conf"
        #{FUNCTION}
        #{"write_env\n" * times}
      SH
      env = { "TEST_MODE" => mode, "TEST_ALLOW_UNSIGNED" => allow_unsigned.to_s, "TEST_LIGHT_MODE" => (light_mode ? "1" : "") }
      out, status = Open3.capture2e(env, "bash", "-c", script)

      assert status.success?, out
      yield File.read(path), path
    end
  end
end
