require "test_helper"
require "tmpdir"

# The nightly backup on a host with no terminal and no timer (SPEC §13.3). What
# matters most is what it refuses to do: run anywhere else, run without a key,
# or fill the disk the diary lives on.
class NightlyBackupJobTest < ActiveJob::TestCase
  KEY = "age1pq1#{"q" * 120}".freeze
  Result = Struct.new(:ok) { def success? = ok }

  setup do
    @dir = Pathname(Dir.mktmpdir("diaberry-nightly"))
    @swapped = []
    # A swapped method runs with the class as `self`, so what it records into
    # has to be a local the block closes over, not an instance variable.
    ran_with = @ran_with = []
    swap(Backup::Hosted, :on?) { true }
    swap(Backup::Recipient, :read) { |*| KEY }
    swap(NightlyBackupJob, :free_bytes) { |*| 10_000_000 }
    swap(NightlyBackupJob, :bytes_to_copy) { 1_000 }
    swap(NightlyBackupJob, :run) do |key|
      ran_with << key
      [ "Wrote /x/diaberry-2026-12-09.tar.age (4.0K)\n", Result.new(true) ]
    end
  end

  teardown do
    @swapped.reverse_each { |target, name, original| target.define_singleton_method(name, original) }
    FileUtils.remove_entry(@dir)
  end

  # Replaces a class's method for one test and puts it back afterwards. (There
  # is no minitest/mock in this suite; see test/integration/profile_test.rb.)
  def swap(target, name, &implementation)
    @swapped << [ target, name, target.method(name) ]
    target.define_singleton_method(name, &implementation)
  end

  # Puts the real method back for a test that wants it, whatever setup swapped
  # in. The first swap holds the real one.
  def unswap(target, name)
    _, _, original = @swapped.find { |swapped, swapped_name, _| swapped == target && swapped_name == name }
    target.define_singleton_method(name, original)
  end

  def logged
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io)
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  test "it runs the backup for the kept key" do
    NightlyBackupJob.perform_now

    assert_equal [ KEY ], @ran_with
  end

  test "it logs what the script said, which is a path and a size" do
    output = logged { NightlyBackupJob.perform_now }

    assert_includes output, "Nightly backup: Wrote /x/diaberry-2026-12-09.tar.age (4.0K)"
  end

  test "it does nothing off a host that has no terminal" do
    swap(Backup::Hosted, :on?) { false }

    NightlyBackupJob.perform_now

    assert_empty @ran_with
  end

  test "it does nothing until a key has been kept" do
    swap(Backup::Recipient, :read) { |*| nil }

    NightlyBackupJob.perform_now

    assert_empty @ran_with
  end

  test "it skips the night, and says so, when the disk has little room" do
    swap(NightlyBackupJob, :free_bytes) { |*| 1_999 }

    output = logged { NightlyBackupJob.perform_now }

    assert_empty @ran_with
    assert_includes output, "Nightly backup skipped: not enough room"
  end

  test "it runs when the room is exactly twice what it copies" do
    swap(NightlyBackupJob, :free_bytes) { |*| 2_000 }

    NightlyBackupJob.perform_now

    assert_equal [ KEY ], @ran_with
  end

  test "it carries on when the room cannot be told" do
    swap(NightlyBackupJob, :free_bytes) { |*| nil }

    NightlyBackupJob.perform_now

    assert_equal [ KEY ], @ran_with
  end

  # ApplicationJob retries a StandardError, so a failing night is a job tried
  # again and, after the third try, a failed execution Solid Queue keeps.
  test "a script that fails is tried again, not swallowed" do
    swap(NightlyBackupJob, :run) { |_key| [ "Encryption failed. No archive was written.\n", Result.new(false) ] }

    assert_enqueued_jobs 1, only: NightlyBackupJob do
      NightlyBackupJob.perform_now
    end
  end

  test "the failure carries the script's words and no key" do
    swap(NightlyBackupJob, :run) { |_key| [ "Encryption failed. No archive was written.\n", Result.new(false) ] }

    error = assert_raises(NightlyBackupJob::Failed) { NightlyBackupJob.new.perform }

    assert_includes error.message, "Encryption failed"
  end

  # The real process, with a stand-in for bin/backup that writes down what it
  # was given.
  test "the script gets a PATH, the key and where to write, and nothing else of ours" do
    fake = @dir.join("fake-backup").tap do |script|
      script.write(<<~'SH')
        #!/bin/bash
        env > "$BACKUP_DIR/env.txt"
        echo "Wrote $BACKUP_DIR/diaberry-2026-12-09.tar.age (4.0K)"
      SH
      script.chmod(0o755)
    end
    unswap(NightlyBackupJob, :run)
    swap(NightlyBackupJob, :script) { fake }
    dir = @dir
    swap(Account::Copies, :backups_dir) { dir }
    was = ENV["SECRET_KEY_BASE"]
    ENV["SECRET_KEY_BASE"] = "not-for-a-child"

    NightlyBackupJob.perform_now

    environment = @dir.join("env.txt").read.lines.to_h { it.chomp.split("=", 2) }
    assert_equal KEY, environment["BACKUP_PUBKEY"]
    assert_equal @dir.to_s, environment["BACKUP_DIR"]
    assert environment["PATH"].present?
    assert environment["DATABASE_PATH"].present?
    assert_not_includes environment.keys, "SECRET_KEY_BASE"
  ensure
    ENV["SECRET_KEY_BASE"] = was
  end

  test "free space is read from df, and a directory it cannot read is none" do
    unswap(NightlyBackupJob, :free_bytes)

    assert_operator NightlyBackupJob.free_bytes(@dir), :>, 0
    assert_nil NightlyBackupJob.free_bytes(@dir.join("not-here"))
  end
end
