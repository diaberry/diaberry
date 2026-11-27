require "test_helper"
require "open3"

# `diaberry-backup`, the host-side wrapper around bin/backup (SPEC §13.3). Its
# first run with a terminal makes the recovery key, shows it once, waits for the
# person to press Enter and only then keeps the public half. This runs the real
# script/backup beside a fake `docker` (one that answers `age-keygen` with a
# fixed pair, and `bin/backup` with the line the real one prints, and logs every
# call it gets), the way channel_switch_test.rb runs the updater.
#
# The terminal is the wrapper's own seam, DIABERRY_TTY. A test run from a
# developer's terminal inherits a real /dev/tty, so "no terminal" could not be
# tested without it, and "wait for Enter" would hang: here it is a missing path
# (no terminal), a file holding a newline (a person who pressed Enter), or
# /dev/null (a terminal that ended before Enter).
class Backup::WrapperTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("script/backup").to_s
  PRIVATE_KEY = "AGE-SECRET-KEY-1FAKEPRIVATEKEYFORTESTINGONLY".freeze
  PUBLIC_KEY = "age1fakepublickeyfortestingonly".freeze

  FAKE_DOCKER = <<~'SH'.freeze
    #!/bin/bash
    # Only `docker exec [-e VAR=value] diaberry <cmd…>`, answered from here.
    echo "$*" >> "$FAKE_DOCKER_LOG"
    [ -z "${FAKE_DOCKER_DOWN:-}" ] || exit 1
    [ "$1" = exec ] || exit 1
    shift
    while [ "$1" = "-e" ]; do export "$2"; shift 2; done
    [ "$1" = diaberry ] || exit 1
    shift
    case "$1" in
      age-keygen)
        echo "# created: 2026-11-27T10:00:00Z"
        echo "# public key: age1fakepublickeyfortestingonly"
        echo "AGE-SECRET-KEY-1FAKEPRIVATEKEYFORTESTINGONLY"
        ;;
      bin/backup)
        echo "pubkey-given=${BACKUP_PUBKEY:-}" >> "$FAKE_DOCKER_LOG"
        # Was the key already in the env file when the backup ran?
        echo "key-in-env-file=$(grep -c '^BACKUP_PUBKEY=' "$FAKE_ENV_FILE")" >> "$FAKE_DOCKER_LOG"
        echo "Wrote /rails/storage/backups/diaberry-2026-11-27.tar.age (12K)"
        ;;
      *) exit 1 ;;
    esac
  SH

  test "no terminal and no key: it says so, exits 0, writes nothing and makes no key" do
    with_install do |env|
      out, err, ok = run_wrapper(env, tty: File.join(env[:root], "no/such/terminal"))

      assert ok, err
      assert_equal "No backup key yet: run diaberry-backup once by hand to make one.\n", out
      assert_empty err
      assert_not_includes File.read(env[:env_file]), "BACKUP_PUBKEY"
      assert_empty docker_calls(env), "no keygen, no backup"
      assert_no_match(/[—–]/, out, "the nightly timer's line has no dash")
    end
  end

  test "a terminal that takes Enter: the key is shown there and not on stdout, then kept, then the backup runs" do
    with_install do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")

      out, err, ok = run_wrapper(env, tty: tty)

      assert ok, err
      shown = File.read(tty)
      assert_includes shown, PRIVATE_KEY, "the key is shown on the terminal"
      assert_includes shown, "then press Enter"
      assert_not_includes out, PRIVATE_KEY, "never on stdout, which a pipe or a log may hold"
      assert_not_includes err, PRIVATE_KEY
      assert_not_includes File.read(env[:env_file]), PRIVATE_KEY, "only the public half is kept"
      assert_equal "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{PUBLIC_KEY}\n", File.read(env[:env_file]),
                   "appended to what was there"
      assert_includes docker_calls(env), "exec -e BACKUP_PUBKEY=#{PUBLIC_KEY} diaberry bin/backup"
      assert_includes docker_calls(env), "pubkey-given=#{PUBLIC_KEY}"
      assert_includes out, "Wrote /rails/storage/backups/diaberry-2026-11-27.tar.age (12K)", "the size line"
      assert_includes out, "Copying it somewhere else", "by hand, the closing advice stays"
    end
  end

  # Nothing is kept until the person says the key is saved. /dev/null is a
  # terminal that ended without an Enter.
  test "a terminal that ends before Enter: no key is kept and no backup runs" do
    with_install do |env|
      out, err, ok = run_wrapper(env, tty: "/dev/null")

      assert_not ok
      assert_includes err, "no key was saved"
      assert_not_includes File.read(env[:env_file]), "BACKUP_PUBKEY"
      assert_equal [ "exec diaberry age-keygen" ], docker_calls(env), "the key was made, then dropped"
      assert_not_includes out + err, PRIVATE_KEY
    end
  end

  test "a key that is already kept: no new key, no prompt, the backup runs" do
    with_install(env_file: "BACKUP_PUBKEY=age1alreadythere\n") do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "")

      out, err, ok = run_wrapper(env, tty: tty)

      assert ok, err
      assert_empty File.read(tty), "the terminal is not touched"
      assert_equal [ "exec -e BACKUP_PUBKEY=age1alreadythere diaberry bin/backup",
                     "pubkey-given=age1alreadythere", "key-in-env-file=1" ], docker_calls(env)
      assert_equal "BACKUP_PUBKEY=age1alreadythere\n", File.read(env[:env_file])
      assert_includes out, "Wrote "
    end
  end

  # The installer calls it once, at the end, with this set: it shows its own
  # lines and keeps its screen short.
  test "called by the installer it says the same things, under its own heading, and no closing advice" do
    with_install do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")

      out, err, ok = run_wrapper(env, tty: tty, "DIABERRY_FROM_INSTALLER" => "1")

      assert ok, err
      assert_includes File.read(tty), "One last thing: your backup recovery key."
      assert_equal "Wrote /rails/storage/backups/diaberry-2026-11-27.tar.age (12K)\n", out
    end

    with_install do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")
      run_wrapper(env, tty: tty)

      assert_not_includes File.read(tty), "One last thing", "by hand it is not the last thing of anything"
      assert_includes File.read(tty), "Your backup recovery key."
    end
  end

  test "nothing the wrapper shows a person has a dash in it" do
    with_install do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")
      run_wrapper(env, tty: tty, "DIABERRY_FROM_INSTALLER" => "1")

      assert_no_match(/[—–]/, File.read(tty))
    end
    with_install do |env|
      _, err, = run_wrapper(env, tty: "/dev/null")

      assert_no_match(/[—–]/, err)
    end
  end

  test "a container that gives no key is said out loud, and nothing is kept" do
    with_install do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")

      _, err, ok = run_wrapper(env, tty: tty, "FAKE_DOCKER_DOWN" => "1")

      assert_not ok
      assert_includes err, "Could not generate a backup key"
      assert_not_includes File.read(env[:env_file]), "BACKUP_PUBKEY"
    end
  end

  private
    # A fake HOME holding install.conf and an env file, and the fake docker. The
    # script looks in /etc/diaberry first; on a machine with a real install that
    # would be the one used, so step aside.
    def with_install(env_file: "SECRET_KEY_BASE=x\n")
      skip "a real install lives in /etc/diaberry" if File.exist?("/etc/diaberry/install.conf")

      Dir.mktmpdir do |dir|
        conf_dir = File.join(dir, "home/.config/diaberry")
        bin = File.join(dir, "bin")
        FileUtils.mkdir_p [ conf_dir, bin ]
        env_path = File.join(dir, "env")
        File.write(env_path, env_file)
        File.write(File.join(conf_dir, "install.conf"), %(DIABERRY_ENV_FILE="#{env_path}"\n))
        File.write(File.join(bin, "docker"), FAKE_DOCKER)
        FileUtils.chmod 0o755, File.join(bin, "docker")

        yield root: dir, home: File.join(dir, "home"), bin: bin, env_file: env_path,
              log: File.join(dir, "docker.log")
      end
    end

    # The script run as the timer would run it, with the terminal pointed where
    # the test says, and stdin closed.
    def run_wrapper(env, tty:, **extra)
      vars = { "HOME" => env[:home], "PATH" => "#{env[:bin]}:#{ENV['PATH']}", "DIABERRY_TTY" => tty,
               "FAKE_DOCKER_LOG" => env[:log], "FAKE_ENV_FILE" => env[:env_file] }.merge(extra)
      out, err, status = Open3.capture3(vars, "bash", SCRIPT, stdin_data: "")
      [ out, err, status.success? ]
    end

    def docker_calls(env)
      File.exist?(env[:log]) ? File.readlines(env[:log], chomp: true) : []
    end
end
