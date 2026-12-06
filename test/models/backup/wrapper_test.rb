require "test_helper"
require "open3"

# `diaberry-backup`, the host-side wrapper around bin/backup (SPEC §13.3). Its
# first run with a terminal makes the recovery key, shows it once, waits for the
# person to press Enter and only then keeps the public half. `--new-key` does
# the same to swap a classical key for a post-quantum one. This runs the real
# script/backup beside a fake `docker` (one that answers `age-keygen -pq` with a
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
  PRIVATE_KEY = "AGE-SECRET-KEY-PQ-1FAKEPRIVATEKEYFORTESTINGONLY".freeze
  # The length of a real one: age1pq1 and 1,952 characters of bech32, 1,959 in
  # all. The wrapper reads and writes it with sed, grep and docker -e, and a
  # line this long is what none of them was written for.
  PUBLIC_KEY = "age1pq1#{"qpzry9x8gf2tvdw0s3jn54khce6mua7l" * 61}".freeze
  # What an install made before this has: age1 and 58 characters, 62 in all.
  CLASSICAL_KEY = "age1#{("qpzry9x8gf2tvdw0s3jn54khce6mua7l" * 2)[0, 58]}".freeze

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
        # An image from before post-quantum keys has an age that does not know -pq.
        if [ -n "${FAKE_AGE_OLD:-}" ]; then
          echo "flag provided but not defined: -pq" >&2
          exit 2
        fi
        [ "${2:-}" = "-pq" ] || exit 1
        echo "# created: 2026-11-27T10:00:00Z"
        if [ -n "${FAKE_AGE_CLASSICAL:-}" ]; then
          echo "# public key: $FAKE_CLASSICAL_KEY"
          echo "AGE-SECRET-KEY-1FAKECLASSICALKEYFORTESTINGONLY"
        else
          echo "# public key: $FAKE_PUBLIC_KEY"
          echo "AGE-SECRET-KEY-PQ-1FAKEPRIVATEKEYFORTESTINGONLY"
        fi
        echo "Public key: $FAKE_PUBLIC_KEY" >&2
        ;;
      bin/backup)
        echo "pubkey-given=${BACKUP_PUBKEY:-}" >> "$FAKE_DOCKER_LOG"
        # Was the key already in the env file when the backup ran, once?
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
      assert_not_includes shown, "OLD key", "a first key has no old one to speak of"
      assert_not_includes out, PRIVATE_KEY, "never on stdout, which a pipe or a log may hold"
      assert_not_includes err, PRIVATE_KEY
      assert_not_includes File.read(env[:env_file]), PRIVATE_KEY, "only the public half is kept"
      assert_equal "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{PUBLIC_KEY}\n", File.read(env[:env_file]),
                   "appended to what was there, all 1,959 characters of it"
      assert_includes docker_calls(env), "exec diaberry age-keygen -pq", "the key is asked for as post-quantum"
      assert_includes docker_calls(env), "exec -e BACKUP_PUBKEY=#{PUBLIC_KEY} diaberry bin/backup"
      assert_includes docker_calls(env), "pubkey-given=#{PUBLIC_KEY}", "and the container gets all of it"
      assert_includes out, "Wrote /rails/storage/backups/diaberry-2026-11-27.tar.age (12K)", "the size line"
      assert_includes out, "Copying it somewhere else", "by hand, the closing advice stays"
      assert_not_includes out, "--new-key", "a post-quantum key has nothing to be told"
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
      assert_equal [ "exec diaberry age-keygen -pq" ], docker_calls(env), "the key was made, then dropped"
      assert_not_includes out + err, PRIVATE_KEY
    end
  end

  test "a key that is already kept: no new key, no prompt, the backup runs" do
    with_install(env_file: "BACKUP_PUBKEY=#{PUBLIC_KEY}\n") do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "")

      out, err, ok = run_wrapper(env, tty: tty)

      assert ok, err
      assert_empty File.read(tty), "the terminal is not touched"
      assert_equal [ "exec -e BACKUP_PUBKEY=#{PUBLIC_KEY} diaberry bin/backup",
                     "pubkey-given=#{PUBLIC_KEY}", "key-in-env-file=1" ], docker_calls(env)
      assert_equal "BACKUP_PUBKEY=#{PUBLIC_KEY}\n", File.read(env[:env_file])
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

  # A host whose helper is newer than its container, which an update brings
  # together, but a hand-run helper can outrun. Falling back to a classical key
  # would be the quiet way to undo all of this, so it stops and says what to do.
  test "an image whose age cannot make a post-quantum key stops, and says to update" do
    with_install do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")

      out, err, ok = run_wrapper(env, tty: tty, "FAKE_AGE_OLD" => "1")

      assert_not ok
      assert_includes err, "Could not generate a backup key"
      assert_includes err, "diaberry-update"
      assert_equal "\n", File.read(tty), "no key was shown: the terminal holds only the Enter it was given"
      assert_not_includes File.read(env[:env_file]), "BACKUP_PUBKEY"
      assert_equal [ "exec diaberry age-keygen -pq" ], docker_calls(env), "and no backup was made with nothing"
      assert_not_includes out, "Wrote"
    end
  end

  test "a container that answers -pq with a classical key is refused, and the key is never shown" do
    with_install do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")

      _, err, ok = run_wrapper(env, tty: tty, "FAKE_AGE_CLASSICAL" => "1")

      assert_not ok
      assert_includes err, "not a post-quantum one"
      assert_equal "\n", File.read(tty), "no key was shown"
      assert_not_includes File.read(env[:env_file]), "BACKUP_PUBKEY"
    end
  end

  test "a file with no newline at its end still gets the key on a line of its own" do
    with_install(env_file: "SECRET_KEY_BASE=x") do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")

      _, err, ok = run_wrapper(env, tty: tty)

      assert ok, err
      assert_equal "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{PUBLIC_KEY}\n", File.read(env[:env_file])
    end
  end

  # ---- an older install: the classical key, and the way off it ---------------

  test "a classical key keeps backing up exactly as before, and says once how to move off it" do
    with_install(env_file: "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{CLASSICAL_KEY}\n") do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "")

      out, err, ok = run_wrapper(env, tty: tty)

      assert ok, err
      assert_empty File.read(tty), "no prompt, no new key, nothing changed on its own"
      assert_equal [ "exec -e BACKUP_PUBKEY=#{CLASSICAL_KEY} diaberry bin/backup",
                     "pubkey-given=#{CLASSICAL_KEY}", "key-in-env-file=1" ], docker_calls(env)
      assert_equal "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{CLASSICAL_KEY}\n", File.read(env[:env_file])
      assert_includes out, "Your backup key is the older kind. diaberry-backup --new-key makes a"
      assert_no_match(/[—–]/, out.lines.grep(/older kind|post-quantum one/).join)
    end
  end

  test "the installer is not told about a key it has just made, or one that is not a plain age key" do
    with_install(env_file: "BACKUP_PUBKEY=#{CLASSICAL_KEY}\n") do |env|
      out, = run_wrapper(env, tty: "/dev/null", "DIABERRY_FROM_INSTALLER" => "1")

      assert_not_includes out, "--new-key"
    end
    [ "age1alreadythere", "age1yubikey1qabcdefghijklmnopqrstuvwxyz0123456789acdefghjklmnpqrstuvwxyz02", "ssh-ed25519 AAAA" ].each do |odd|
      with_install(env_file: "BACKUP_PUBKEY=#{odd}\n") do |env|
        out, = run_wrapper(env, tty: "/dev/null")

        assert_not_includes out, "--new-key", odd
      end
    end
  end

  test "--new-key: the new key is shown on the terminal with the old one's warning, and replaces the old in the env file" do
    with_install(env_file: "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{CLASSICAL_KEY}\nDIABERRY_LOW_MEMORY=1\n") do |env|
      File.chmod(0o640, env[:env_file])
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")

      out, err, ok = run_wrapper(env, tty: tty, args: [ "--new-key" ])

      assert ok, err
      shown = File.read(tty)
      assert_includes shown, PRIVATE_KEY
      assert_includes shown, "A new backup recovery key."
      assert_includes shown, "post-quantum"
      assert_includes shown, "Your OLD key still opens the backups made until now, so keep it too."
      assert_includes shown, "Do not throw it away yet."
      assert_includes shown, "then press Enter"
      assert_not_includes out + err, PRIVATE_KEY, "never on stdout"

      kept = File.read(env[:env_file])
      assert_equal "SECRET_KEY_BASE=x\nDIABERRY_LOW_MEMORY=1\nBACKUP_PUBKEY=#{PUBLIC_KEY}\n", kept,
                   "the old line is gone, the others are as they were, the new one is whole"
      assert_equal 1, kept.scan(/^BACKUP_PUBKEY=/).size
      assert_not_includes kept, CLASSICAL_KEY
      assert_equal 0o640, File.stat(env[:env_file]).mode & 0o777, "the file keeps its mode"
      assert_equal [ "env" ], Dir.children(File.dirname(env[:env_file])), "no temporary copy left behind"

      assert_equal [ "exec diaberry age-keygen -pq", "exec -e BACKUP_PUBKEY=#{PUBLIC_KEY} diaberry bin/backup",
                     "pubkey-given=#{PUBLIC_KEY}", "key-in-env-file=1" ], docker_calls(env),
                   "the backup that follows is locked with the new key"
      assert_includes out, "Wrote "
      assert_includes out, "From now on every backup is locked with the new key."
      assert_includes out, "the old key opens them"
    end
  end

  test "--new-key: a terminal that ends before Enter changes nothing, and the old key is still the one in use" do
    with_install(env_file: "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{CLASSICAL_KEY}\n") do |env|
      before = File.read(env[:env_file])

      out, err, ok = run_wrapper(env, tty: "/dev/null", args: [ "--new-key" ])

      assert_not ok
      assert_includes err, "nothing was changed"
      assert_includes err, "old key is still the one in use"
      assert_equal before, File.read(env[:env_file])
      assert_equal [ "exec diaberry age-keygen -pq" ], docker_calls(env), "no backup was run with a key nobody saved"
      assert_not_includes out + err, PRIVATE_KEY
    end
  end

  test "--new-key with no terminal changes nothing, makes no key and says so" do
    with_install(env_file: "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{CLASSICAL_KEY}\n") do |env|
      before = File.read(env[:env_file])

      out, err, ok = run_wrapper(env, tty: File.join(env[:root], "no/such/terminal"), args: [ "--new-key" ])

      assert_not ok, "a person asked for something and did not get it"
      assert_includes err, "run diaberry-backup --new-key in a terminal"
      assert_includes err, "Nothing was changed."
      assert_empty out
      assert_equal before, File.read(env[:env_file])
      assert_empty docker_calls(env), "no key was made for a screen nobody is at"
    end
  end

  test "--new-key when the key is already post-quantum says there is nothing to do" do
    with_install(env_file: "BACKUP_PUBKEY=#{PUBLIC_KEY}\n") do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "")

      out, err, ok = run_wrapper(env, tty: tty, args: [ "--new-key" ])

      assert ok, err
      assert_equal "Your backup key is already the post-quantum kind. There is nothing to change.\n", out
      assert_empty File.read(tty)
      assert_empty docker_calls(env), "no key, no backup"
      assert_equal "BACKUP_PUBKEY=#{PUBLIC_KEY}\n", File.read(env[:env_file])
    end
  end

  test "--new-key with no key at all is simply the first key, and talks of no old one" do
    with_install do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")

      out, err, ok = run_wrapper(env, tty: tty, args: [ "--new-key" ])

      assert ok, err
      shown = File.read(tty)
      assert_includes shown, "Your backup recovery key."
      assert_not_includes shown, "OLD key"
      assert_equal "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{PUBLIC_KEY}\n", File.read(env[:env_file])
      assert_not_includes out, "From now on every backup is locked with the new key"
    end
  end

  test "--new-key that cannot write the env file says so, and the old key is still there" do
    skip "root can write anywhere" if Process.uid.zero?

    with_install(env_file: "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{CLASSICAL_KEY}\n") do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")
      before = File.read(env[:env_file])
      File.chmod(0o500, File.dirname(env[:env_file]))

      _, err, ok = run_wrapper(env, tty: tty, args: [ "--new-key" ])

      assert_not ok
      assert_includes err, "Could not write the key to"
      assert_includes err, "Nothing was changed."
      assert_equal before, File.read(env[:env_file])
      assert_not_includes docker_calls(env).join("\n"), "bin/backup", "no backup was run with a key that was not kept"
    ensure
      File.chmod(0o700, File.dirname(env[:env_file]))
    end
  end

  test "an argument it does not know is told so, and nothing runs" do
    with_install(env_file: "BACKUP_PUBKEY=#{CLASSICAL_KEY}\n") do |env|
      [ [ "--newkey" ], [ "--new-key", "--force" ], [ "new-key" ] ].each do |args|
        _, err, ok = run_wrapper(env, tty: "/dev/null", args: args)

        assert_not ok, args.inspect
        assert_equal "Usage: diaberry-backup [--new-key]\n", err
      end
      assert_empty docker_calls(env)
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
    # The swap: what it shows on the terminal, what it says on stdout and stderr.
    with_install(env_file: "BACKUP_PUBKEY=#{CLASSICAL_KEY}\n") do |env|
      tty = File.join(env[:root], "terminal")
      File.write(tty, "\n")
      out, err, = run_wrapper(env, tty: tty, args: [ "--new-key" ])

      assert_no_match(/[—–]/, File.read(tty), "the new key's screen")
      assert_no_match(/[—–]/, err)
      assert_no_match(/[—–]/, out.lines.grep(/From now on|before are removed|old key opens/).join)
      assert_includes out, "From now on", "the lines checked above were there to check"
    end
    with_install(env_file: "BACKUP_PUBKEY=#{CLASSICAL_KEY}\n") do |env|
      _, err, = run_wrapper(env, tty: "/dev/null", args: [ "--new-key" ])

      assert_no_match(/[—–]/, err)
    end
  end

  private
    # A fake HOME holding install.conf and an env file, and the fake docker. The
    # script looks in /etc/diaberry first; on a machine with a real install that
    # would be the one used, so step aside. The env file has a directory of its
    # own, because a swap writes a copy beside it and moves it over.
    def with_install(env_file: "SECRET_KEY_BASE=x\n")
      skip "a real install lives in /etc/diaberry" if File.exist?("/etc/diaberry/install.conf")

      Dir.mktmpdir do |dir|
        conf_dir = File.join(dir, "home/.config/diaberry")
        bin = File.join(dir, "bin")
        FileUtils.mkdir_p [ conf_dir, bin, File.join(dir, "conf") ]
        env_path = File.join(dir, "conf/env")
        File.write(env_path, env_file)
        File.chmod(0o600, env_path)
        File.write(File.join(conf_dir, "install.conf"), %(DIABERRY_ENV_FILE="#{env_path}"\n))
        File.write(File.join(bin, "docker"), FAKE_DOCKER)
        FileUtils.chmod 0o755, File.join(bin, "docker")

        yield root: dir, home: File.join(dir, "home"), bin: bin, env_file: env_path,
              log: File.join(dir, "docker.log")
      end
    end

    # The script run as the timer would run it, with the terminal pointed where
    # the test says, and stdin closed.
    def run_wrapper(env, tty:, args: [], **extra)
      vars = { "HOME" => env[:home], "PATH" => "#{env[:bin]}:#{ENV['PATH']}", "DIABERRY_TTY" => tty,
               "FAKE_DOCKER_LOG" => env[:log], "FAKE_ENV_FILE" => env[:env_file],
               "FAKE_PUBLIC_KEY" => PUBLIC_KEY, "FAKE_CLASSICAL_KEY" => CLASSICAL_KEY }.merge(extra)
      out, err, status = Open3.capture3(vars, "bash", SCRIPT, *args, stdin_data: "")
      [ out, err, status.success? ]
    end

    def docker_calls(env)
      File.exist?(env[:log]) ? File.readlines(env[:log], chomp: true) : []
    end
end
