require "test_helper"
require "open3"
require "tmpdir"

# `bin/backup` itself (SPEC §13.3), run for real beside a fake `age` and a fake
# `sqlite3`, so the test needs neither installed. The fake `age` copies what it
# is given, or fails when FAKE_AGE_FAIL is set.
#
# The case it exists for: a backup that fails must leave an archive made
# earlier the same day exactly as it was. It used to write to the final name
# and delete it on failure, which took the good one with it.
class Backup::ArchiveTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("bin/backup").to_s

  FAKE_AGE = <<~'SH'.freeze
    #!/bin/bash
    [ -z "${FAKE_AGE_ARGS:-}" ] || printf '%s\n' "$@" > "$FAKE_AGE_ARGS"
    [ -z "${FAKE_AGE_FAIL:-}" ] || { cat > /dev/null; exit 1; }
    cat
  SH

  # `sqlite3 <db> ".backup '<path>'"`: make the file it names.
  FAKE_SQLITE3 = <<~'SH'.freeze
    #!/bin/bash
    path="${2#.backup \'}"
    echo "a snapshot" > "${path%\'}"
  SH

  test "a failing backup leaves an archive made earlier the same day exactly as it was" do
    with_install do |env|
      archive = File.join(env[:backups], "diaberry-#{Time.now.strftime("%F")}.tar.age")
      File.write(archive, "yesterday's good backup, made an hour ago")

      _out, err, status = run_backup(env, "FAKE_AGE_FAIL" => "1")

      assert_not status.success?
      assert_includes err, "No archive was written."
      assert_equal "yesterday's good backup, made an hour ago", File.read(archive)
      assert_equal [ File.basename(archive) ], Dir.children(env[:backups]), "and nothing half-written beside it"
    end
  end

  test "a failing backup with no earlier archive leaves nothing behind" do
    with_install do |env|
      _out, _err, status = run_backup(env, "FAKE_AGE_FAIL" => "1")

      assert_not status.success?
      assert_empty Dir.children(env[:backups])
    end
  end

  test "a backup that works replaces the earlier one of the day and leaves no partial file" do
    with_install do |env|
      archive = File.join(env[:backups], "diaberry-#{Time.now.strftime("%F")}.tar.age")
      File.write(archive, "an older backup")

      out, err, status = run_backup(env)

      assert status.success?, err
      assert_includes out, "Wrote #{archive}"
      assert_not_equal "an older backup", File.read(archive)
      assert_equal [ File.basename(archive) ], Dir.children(env[:backups])
    end
  end

  # A post-quantum recipient is 1,959 characters (SPEC §13.3). bin/backup hands
  # it to age as one argument, and does nothing else with it.
  test "a post-quantum recipient, nearly two thousand characters, reaches age whole" do
    with_install do |env|
      key = "age1pq1#{"qpzry9x8gf2tvdw0s3jn54khce6mua7l" * 61}"
      args = File.join(env[:root], "age-args")

      _out, err, status = run_backup(env, "BACKUP_PUBKEY" => key, "FAKE_AGE_ARGS" => args)

      assert status.success?, err
      assert_equal [ "-r", key ], File.readlines(args, chomp: true)
    end
  end

  test "a classical recipient reaches age the same way, as it always did" do
    with_install do |env|
      key = "age1#{("qpzry9x8gf2tvdw0s3jn54khce6mua7l" * 2)[0, 58]}"
      args = File.join(env[:root], "age-args")

      _out, err, status = run_backup(env, "BACKUP_PUBKEY" => key, "FAKE_AGE_ARGS" => args)

      assert status.success?, err
      assert_equal [ "-r", key ], File.readlines(args, chomp: true)
    end
  end

  test "with no key it still refuses, and names the post-quantum way to make one" do
    with_install do |env|
      _out, err, status = run_backup(env, "BACKUP_PUBKEY" => "")

      assert_not status.success?
      assert_includes err, "BACKUP_PUBKEY is not set."
      assert_includes err, "age-keygen -pq -o"
      assert_includes err, "age1pq1..."
      assert_empty Dir.children(env[:backups]), "and nothing was written"
    end
  end

  private

  def with_install
    Dir.mktmpdir("diaberry-archive") do |root|
      bin = File.join(root, "bin")
      backups = File.join(root, "backups")
      FileUtils.mkdir_p([ bin, backups ])
      File.write(File.join(root, "production.sqlite3"), "not a real database, the fake sqlite3 never reads it")
      { "age" => FAKE_AGE, "sqlite3" => FAKE_SQLITE3 }.each do |name, body|
        File.write(File.join(bin, name), body)
        File.chmod(0o755, File.join(bin, name))
      end
      yield root: root, bin: bin, backups: backups
    end
  end

  def run_backup(env, extra = {})
    vars = {
      "PATH" => "#{env[:bin]}:#{ENV["PATH"]}",
      "DATABASE_PATH" => File.join(env[:root], "production.sqlite3"),
      "BACKUP_DIR" => env[:backups],
      "BACKUP_PUBKEY" => "age1fakepublickeyfortestingonly"
    }.merge(extra)
    Open3.capture3(vars, "bash", SCRIPT)
  end
end
