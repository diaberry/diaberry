require "test_helper"
require "tmpdir"

# The snapshots, archives and set-aside diaries an erase takes with it (SPEC
# §6.5, §13.3). Every test here works in a temporary directory and never in
# `storage/`: this code
# deletes files, and one that was pointed at a developer's own backups would
# be the worst bug it could ship.
class Account::CopiesTest < ActiveSupport::TestCase
  setup do
    @root = Pathname(Dir.mktmpdir("diaberry-copies"))
    @snapshots = @root.join("snapshots").tap(&:mkpath)
    @backups = @root.join("backups").tap(&:mkpath)
    @storage = @root.join("storage").tap(&:mkpath)
  end

  teardown { FileUtils.remove_entry(@root) }

  def touch(directory, name) = directory.join(name).tap { it.write("x") }

  def copies
    Account::Copies.new(snapshots: @snapshots, backups: @backups, database: @storage,
                        recipient: @storage.join("backup_recipient"))
  end

  test "it removes every snapshot and every archive, encrypted or not" do
    snapshots = %w[production.sqlite3 production_cache.sqlite3 production_queue.sqlite3]
                  .map { touch(@snapshots, it) }
    archives = %w[diaberry-2026-09-01.tar.age diaberry-2026-09-02.tar.age diaberry-2026-09-03.tar]
                 .map { touch(@backups, it) }

    assert_empty copies.remove

    assert_empty (snapshots + archives).select(&:exist?)
  end

  # Profile → About reads the newest of these (Backup::Status); the erase removes
  # them. What counts as one is decided once, here.
  test "archives are the regular files named like one, in that directory only" do
    keep = %w[diaberry-2026-09-01.tar.age diaberry-2026-09-02.tar].map { touch(@backups, it) }
    touch(@backups, "notes.txt")
    touch(@backups, "other.tar.age")
    touch(@backups, "diaberry-2026-09-01.tar.age.partial")
    (@backups / "diaberry-dir.tar").mkpath
    (@backups / "older").mkpath
    touch(@backups / "older", "diaberry-2026-01-01.tar.age")
    File.symlink(touch(@root, "diaberry-2026-09-03.tar.age"), @backups.join("diaberry-2026-09-03.tar.age"))

    assert_equal keep.sort, Account::Copies.archives(@backups).sort
    assert_empty Account::Copies.archives(@backups.join("not-here"))
  end

  test "it leaves what it does not know by name, and anything below the directory" do
    keep = [ touch(@snapshots, "README.txt"), touch(@backups, "notes.txt"),
             touch(@backups, "other.tar.age"), touch(@backups, "diaberry-2026-09-01.tar.age.partial") ]
    (@backups / "older").mkpath
    keep << touch(@backups / "older", "diaberry-2026-01-01.tar.age")
    keep << touch(@root, "diaberry-2026-09-01.tar.age")
    touch(@snapshots, "production.sqlite3")

    copies.remove

    assert_empty keep.reject(&:exist?)
    assert_not @snapshots.join("production.sqlite3").exist?
  end

  # A link is not a file of ours: what it points at may be anywhere, and
  # deleting through it is how an erase would reach outside the two directories.
  test "it never follows a symlink out of the directory" do
    outside = touch(@root, "elsewhere.sqlite3")
    link = @snapshots.join("linked.sqlite3")
    link.make_symlink(outside)

    copies.remove

    assert outside.exist?
    assert link.symlink?
  end

  # `bin/restore` moves the diary it replaces to `<database>.before-restore-<seconds>`
  # in the directory the live database is in. That file is a whole diary. The
  # live database beside it is not a copy: an erase empties it and leaves it.
  test "it removes the diary a restore set aside, and leaves the live database and its neighbours" do
    set_aside = %w[production.sqlite3.before-restore-1765123456 production.sqlite3.before-restore-1765999999]
                  .map { touch(@storage, it) }
    keep = %w[production.sqlite3 production_cache.sqlite3 production_queue.sqlite3 notes.txt
              production.sqlite3.before-restore- production.sqlite3.before-restore-later
              other.before-restore-1765123456].map { touch(@storage, it) }
    (@storage / "files").mkpath
    keep << touch(@storage / "files", "production.sqlite3.before-restore-1765123456")

    assert_empty copies.remove

    assert_empty set_aside.select(&:exist?)
    assert_empty keep.reject(&:exist?)
  end

  test "a set-aside diary that will not go is named with the directory it is in" do
    skip "root can delete anything, so nothing here would stay" if Process.uid.zero?

    stuck = touch(@storage, "production.sqlite3.before-restore-1765123456")
    @storage.chmod(0o555)

    assert_equal [ "storage/production.sqlite3.before-restore-1765123456" ], copies.remove
    assert stuck.exist?
  ensure
    @storage.chmod(0o755)
  end

  test "a set-aside diary that is a symlink is not followed out of the directory" do
    outside = touch(@root, "elsewhere.sqlite3")
    link = @storage.join("production.sqlite3.before-restore-1765123456")
    link.make_symlink(outside)

    copies.remove

    assert outside.exist?
    assert link.symlink?
  end

  test "a directory that is itself a link is not entered, and is said to be left" do
    elsewhere = @root.join("elsewhere").tap(&:mkpath)
    kept = touch(elsewhere, "diaberry-2026-09-01.tar.age")
    @backups.rmdir
    @backups.make_symlink(elsewhere)

    assert_equal [ "backups/" ], copies.remove
    assert kept.exist?
  end

  test "a directory that is not there is nothing to remove" do
    @backups.rmdir

    assert_empty copies.remove
  end

  # The rest of the erase is done by now, and a person has to be told what is
  # left rather than shown an error over a diary that is already empty. A
  # directory nobody can write to is the honest way to make a file stay.
  test "a file that will not go is reported, and the rest still go" do
    skip "root can delete anything, so nothing here would stay" if Process.uid.zero?

    stuck = touch(@backups, "diaberry-2026-09-01.tar.age")
    @backups.chmod(0o555)
    gone = touch(@snapshots, "production.sqlite3")

    assert_equal [ "backups/diaberry-2026-09-01.tar.age" ], copies.remove

    assert stuck.exist?
    assert_not gone.exist?
  ensure
    @backups.chmod(0o755)
  end

  # The padlock of a host with no terminal (Backup::Recipient). A reset is a
  # fresh install, and the next person to set up makes a key of their own.
  test "it removes the kept backup key, and leaves the files beside it" do
    recipient = touch(@storage, "backup_recipient")
    keep = %w[production.sqlite3 notes.txt].map { touch(@storage, it) }

    assert_empty copies.remove

    assert_not recipient.exist?
    assert_empty keep.reject(&:exist?)
  end

  test "a kept key that is a symlink is not followed out of the directory" do
    outside = touch(@root, "elsewhere")
    link = @storage.join("backup_recipient")
    link.make_symlink(outside)

    assert_empty copies.remove

    assert outside.exist?
    assert link.symlink?
  end

  test "a kept key that will not go is named with the directory it is in" do
    skip "root can delete anything, so nothing here would stay" if Process.uid.zero?

    stuck = touch(@storage, "backup_recipient")
    @storage.chmod(0o555)

    assert_equal [ "storage/backup_recipient" ], copies.remove
    assert stuck.exist?
  ensure
    @storage.chmod(0o755)
  end

  # `config/environments/test.rb` points the defaults away from `storage/`, so
  # that no test that erases the account can reach a developer's own copies.
  # This is the test that fails if somebody takes that away.
  test "the test environment never points at the real storage directory" do
    real = Rails.root.join("storage").to_s

    [ Account::Copies.snapshots_dir, Account::Copies.backups_dir, Account::Copies.database_dir,
      Account::Copies.recipient_path ].each do |directory|
      assert_not directory.to_s.start_with?(real), "#{directory} is inside #{real}"
    end
  end

  test "outside the test environment the copies are where the scripts put them" do
    configured = Rails.configuration.x.copies
    was = [ configured.snapshots_dir, configured.backups_dir, configured.database_dir, configured.recipient_path ]
    configured.snapshots_dir = configured.backups_dir = configured.database_dir = configured.recipient_path = nil

    assert_equal Rails.root.join("storage/snapshots"), Account::Copies.snapshots_dir
    assert_equal Rails.root.join("storage/backups"), Account::Copies.backups_dir
    assert_equal Rails.root.join("storage"), Account::Copies.database_dir
    assert_equal Rails.root.join("storage/backup_recipient"), Account::Copies.recipient_path
    with_env("BACKUP_DIR" => "/mnt/nightly") do
      assert_equal Pathname("/mnt/nightly"), Account::Copies.backups_dir
    end
  ensure
    configured.snapshots_dir, configured.backups_dir, configured.database_dir, configured.recipient_path = was
  end
end
