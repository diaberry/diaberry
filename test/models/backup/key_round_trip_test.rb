require "test_helper"
require "open3"
require "tmpdir"
require_relative "../../support/age_archives"

# A backup made and put back with a real age (SPEC §13.3): the post-quantum key
# a new install gets, the classical one an older install still holds, both in
# one key file, and the wrong key. This runs the real bin/backup and bin/restore
# and the real `age` and `age-keygen`, because the fake `age` in archive_test.rb
# proves only that the script's shell is right, and the question here is
# whether what age writes is what the app and the restore read.
#
# It needs an age that can make a post-quantum key (1.3 or newer), and skips,
# with what to install, where there is none. CI installs the one the image ships.
#
# The scripts run from a copy in a temporary root, so that bin/restore, which
# replaces `storage/files` beside itself, can never touch this checkout's own.
# Only `sqlite3` is a stand-in, one that copies the "database" it is given: the
# archive is a tar of whatever it makes.
class Backup::KeyRoundTripTest < ActiveSupport::TestCase
  DIARY = "the diary, as it was on the night of the backup\n".freeze

  FAKE_SQLITE3 = <<~'SH'.freeze
    #!/bin/bash
    path="${2#.backup \'}"
    cp "$1" "${path%\'}"
  SH

  # `docker exec [-e VAR=value] diaberry <cmd>`, run here and for real: the
  # container's age-keygen and its bin/backup are this machine's.
  REAL_DOCKER = <<~'SH'.freeze
    #!/bin/bash
    echo "$*" >> "$ROUND_TRIP_LOG"
    [ "$1" = exec ] || exit 1
    shift
    while [ "$1" = "-e" ]; do export "$2"; shift 2; done
    [ "$1" = diaberry ] || exit 1
    shift
    case "$1" in
      age-keygen) exec age-keygen "${@:2}" ;;
      bin/backup) exec "$ROUND_TRIP_ROOT/bin/backup" ;;
      *) exit 1 ;;
    esac
  SH

  # ---- the post-quantum key a new install gets -----------------------------

  test "a post-quantum key: backed up, locked with a hybrid recipient, and put back" do
    with_install do |root|
      identity, pubkey = make_key(root, "new", pq: true)

      assert_match(/\Aage1pq1[a-z0-9]+\z/, pubkey)
      assert_operator pubkey.size, :>, 1900, "the recipient is about 1,950 characters"
      out, err, status = backup(root, pubkey)

      assert status.success?, err
      assert_includes out, "Wrote "
      archive = Dir[File.join(root, "backups", "diaberry-*.tar.age")].first
      assert archive, "an archive was written"
      assert_match(/\Aage-encryption.org\/v1\n-> mlkem768x25519 /, File.binread(archive, 64))
      assert_equal :post_quantum, Backup::Key.of(archive), "and the app reads it as that"
      assert_equal [ File.basename(archive) ], Dir.children(File.join(root, "backups")), "no partial file beside it"

      restored, = restore_into_fresh(root, archive, identity)

      assert_equal DIARY, File.read(restored)
      assert_equal "pretend png", File.read(File.join(root, "storage/files/avatar.png")), "the avatar came back too"
    end
  end

  # ---- the classical key an older install holds ----------------------------

  test "a classical key still backs up and restores exactly as before" do
    with_install do |root|
      identity, pubkey = make_key(root, "old", pq: false)

      assert_match(/\Aage1[a-z0-9]{58}\z/, pubkey)
      assert_not_includes pubkey, "age1pq1"
      _, err, status = backup(root, pubkey)

      assert status.success?, "age 1.4 warns about a classical key and carries on: #{err}"
      archive = Dir[File.join(root, "backups", "diaberry-*.tar.age")].first
      assert_match(/\Aage-encryption.org\/v1\n-> X25519 /, File.binread(archive, 64))
      assert_equal :classical, Backup::Key.of(archive)

      restored, = restore_into_fresh(root, archive, identity)

      assert_equal DIARY, File.read(restored)
    end
  end

  # ---- the swap: old archives need the old key ------------------------------

  test "one key file holding both keys opens an archive made with either" do
    with_install do |root|
      old_identity, old_pubkey = make_key(root, "old", pq: false)
      new_identity, new_pubkey = make_key(root, "new", pq: true)
      File.write(File.join(root, "keys/both"), File.read(old_identity) + File.read(new_identity))
      File.write(File.join(root, "keys/both-reversed"), File.read(new_identity) + File.read(old_identity))
      old_archive = backup_to(root, old_pubkey, "from-old")
      new_archive = backup_to(root, new_pubkey, "from-new")

      %w[both both-reversed].each do |file|
        [ old_archive, new_archive ].each do |archive|
          restored, _, status = restore_into_fresh(root, archive, File.join(root, "keys", file))

          assert status.success?, "#{file} on #{File.basename(File.dirname(archive))}"
          assert_equal DIARY, File.read(restored)
        end
      end
    end
  end

  test "the wrong key will not open an archive, says why, and changes nothing" do
    with_install do |root|
      old_identity, old_pubkey = make_key(root, "old", pq: false)
      new_identity, new_pubkey = make_key(root, "new", pq: true)
      old_archive = backup_to(root, old_pubkey, "from-old")
      new_archive = backup_to(root, new_pubkey, "from-new")
      database = File.join(root, "restored.sqlite3")
      File.write(database, "what is there now")
      files = File.join(root, "storage/files/avatar.png")

      [ [ old_archive, new_identity ], [ new_archive, old_identity ] ].each do |archive, identity|
        _, err, status = restore(root, archive, identity, database)

        assert_not status.success?
        assert_includes err, "could not be opened with the key in BACKUP_IDENTITY"
        assert_includes err, "diaberry-backup --new-key"
        assert_includes err, "OLD one"
        assert_includes err, "Nothing was changed."
        assert_equal "what is there now", File.read(database)
        assert_equal [ "restored.sqlite3" ], Dir.children(root).grep(/restored/), "no .before-restore copy was made"
        assert_equal "pretend png", File.read(files)
      end
    end
  end

  test "a restore with no key says to give one, as it always did" do
    with_install do |root|
      _, pubkey = make_key(root, "new", pq: true)
      archive = backup_to(root, pubkey, "from-new")

      _, err, status = restore(root, archive, nil, File.join(root, "restored.sqlite3"))

      assert_not status.success?
      assert_includes err, "Set BACKUP_IDENTITY to the age private key file that matches this archive."
    end
  end

  test "an archive that is plaintext on purpose still restores with no key at all" do
    with_install do |root|
      _, err, status = Open3.capture3(env(root, "BACKUP_ALLOW_PLAINTEXT" => "1"), "bash", File.join(root, "bin/backup"))
      assert status.success?, err
      archive = Dir[File.join(root, "backups", "diaberry-*.tar")].first

      restored, = restore_into_fresh(root, archive, nil)

      assert_equal DIARY, File.read(restored)
    end
  end

  test "a recipient that is not a key writes no archive" do
    with_install do |root|
      _, err, status = backup(root, "age1pq1thisisnotakey")

      assert_not status.success?
      assert_includes err, "Encryption failed. No archive was written."
      assert_empty Dir.children(File.join(root, "backups"))
    end
  end

  # ---- the whole flow, with nothing faked but sqlite3 and docker's own door -----

  # The one that matters: the key the wrapper shows a person is the key that
  # opens what the wrapper then backed up, with the container's age-keygen and
  # bin/backup being the real ones. A private key that did not match the public
  # half kept, or a recipient the env file mangled, would be a backup nobody can
  # open, found out on the worst day.
  test "the key the wrapper shows opens the backup it then makes, and the old key opens the old one" do
    skip "a real install lives in /etc/diaberry" if File.exist?("/etc/diaberry/install.conf")

    with_install do |root|
      old_identity, old_pubkey = make_key(root, "old", pq: false)
      old_archive = backup_to(root, old_pubkey, "from-old")
      home = File.join(root, "home")
      FileUtils.mkdir_p [ File.join(home, ".config/diaberry"), File.join(root, "conf"), File.join(root, "shim") ]
      env_file = File.join(root, "conf/env")
      File.write(env_file, "SECRET_KEY_BASE=x\nBACKUP_PUBKEY=#{old_pubkey}\n")
      File.write(File.join(home, ".config/diaberry/install.conf"), %(DIABERRY_ENV_FILE="#{env_file}"\n))
      File.write(File.join(root, "shim/docker"), REAL_DOCKER)
      File.chmod(0o755, File.join(root, "shim/docker"))
      tty = File.join(root, "terminal")
      File.write(tty, "\n")

      vars = env(root, "HOME" => home, "DIABERRY_TTY" => tty, "ROUND_TRIP_ROOT" => root,
                       "ROUND_TRIP_LOG" => File.join(root, "docker.log"),
                       "PATH" => "#{File.join(root, "shim")}:#{File.join(root, "tools")}:#{ENV["PATH"]}")
      out, err, status = Open3.capture3(vars, "bash", Rails.root.join("script/backup").to_s, "--new-key")

      assert status.success?, err
      shown = File.read(tty)
      new_private = shown[/AGE-SECRET-KEY-PQ-1[A-Z0-9]+/]
      assert new_private, "the new private key is on the terminal"
      assert_not_includes out + err, new_private, "and nowhere else"

      kept = File.read(env_file)[/^BACKUP_PUBKEY=(\S+)$/, 1]
      assert_match(/\Aage1pq1/, kept)
      assert_equal 1, File.read(env_file).scan(/^BACKUP_PUBKEY=/).size
      assert_not_equal old_pubkey, kept

      fresh_archive = Dir[File.join(root, "backups", "diaberry-*.tar.age")].first
      assert_equal :post_quantum, Backup::Key.of(fresh_archive), "tonight's backup is locked with the new key"

      new_identity = File.join(root, "keys/shown")
      File.write(new_identity, "#{new_private}\n")
      restored, _, restored_status = restore_into_fresh(root, fresh_archive, new_identity)
      assert restored_status.success?
      assert_equal DIARY, File.read(restored), "the key it showed opens it"

      restored_old, _, old_status = restore_into_fresh(root, old_archive, old_identity)
      assert old_status.success?
      assert_equal DIARY, File.read(restored_old), "and the old key still opens the old archive"

      _, wrong, wrong_status = restore(root, old_archive, new_identity, File.join(root, "never.sqlite3"))
      assert_not wrong_status.success?, "but the new key does not open the old archive"
      assert_includes wrong, "OLD one"
    end
  end

  private
    def with_install
      skip AgeArchives::SKIP unless AgeArchives.post_quantum_capable?

      Dir.mktmpdir("diaberry-round-trip") do |root|
        FileUtils.mkdir_p %w[bin tools storage/files backups keys].map { File.join(root, it) }
        %w[backup restore].each do |name|
          FileUtils.cp(Rails.root.join("bin", name), File.join(root, "bin", name))
          FileUtils.chmod(0o755, File.join(root, "bin", name))
        end
        File.write(File.join(root, "tools/sqlite3"), FAKE_SQLITE3)
        FileUtils.chmod(0o755, File.join(root, "tools/sqlite3"))
        File.write(File.join(root, "production.sqlite3"), DIARY)
        File.write(File.join(root, "storage/files/avatar.png"), "pretend png")
        yield root
      end
    end

    def env(root, extra = {})
      { "PATH" => "#{File.join(root, "tools")}:#{ENV["PATH"]}",
        "DATABASE_PATH" => File.join(root, "production.sqlite3"),
        "BACKUP_DIR" => File.join(root, "backups"),
        "BACKUP_PUBKEY" => nil, "BACKUP_IDENTITY" => nil, "BACKUP_ALLOW_PLAINTEXT" => nil }.merge(extra)
    end

    # age-keygen, as a person would run it. With -o the public key goes to the
    # file as a comment, and to stderr.
    def make_key(root, name, pq:)
      path = File.join(root, "keys", name)
      _, err, status = Open3.capture3("age-keygen", pq ? "-pq" : "-pq=false", "-o", path)
      assert status.success?, err
      [ path, File.read(path)[/^# public key: (\S+)$/, 1] ]
    end

    def backup(root, pubkey, to: "backups")
      Open3.capture3(env(root, "BACKUP_PUBKEY" => pubkey, "BACKUP_DIR" => File.join(root, to)),
                     "bash", File.join(root, "bin/backup"))
    end

    # An archive of its own directory, so two keys' archives can be told apart,
    # since a day has one name.
    def backup_to(root, pubkey, directory)
      FileUtils.mkdir_p(File.join(root, directory))
      _, err, status = backup(root, pubkey, to: directory)
      assert status.success?, err
      Dir[File.join(root, directory, "diaberry-*.tar.age")].first
    end

    def restore(root, archive, identity, database)
      Open3.capture3(env(root, "BACKUP_IDENTITY" => identity, "DATABASE_PATH" => database),
                     "bash", File.join(root, "bin/restore"), archive)
    end

    # Restores into a database that is not there yet, after taking the avatar
    # away so that it is seen to come back. Returns the database's path, then
    # what restore said and how it went.
    def restore_into_fresh(root, archive, identity)
      database = File.join(root, "restored-#{SecureRandom.hex(4)}.sqlite3")
      FileUtils.rm_rf(File.join(root, "storage/files"))
      out, err, status = restore(root, archive, identity, database)
      assert status.success?, err
      [ database, out + err, status ]
    end
end
