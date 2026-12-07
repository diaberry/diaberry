require "test_helper"
require "open3"
require "tmpdir"

# What `bin/restore` leaves behind, and what deleting the account does about it
# (SPEC §6.5, §13.3). A restore does not overwrite the diary it replaces: it
# keeps it as `production.sqlite3.before-restore-<seconds>`, a whole diary, and
# the screen that says *"Everything is gone"* has to take it too.
#
# The real script is run, not a stand-in for it, because the thing under test is
# that the name the script writes is the name the erase looks for. A change to
# one that the other did not follow leaves a copy of the diary on the disk and
# no unit test on either side would notice. A plaintext archive, so that the
# test needs no `age`, and a temporary install, so that the script's `storage/`
# is not the repository's own.
class Account::BeforeRestoreTest < ActiveSupport::TestCase
  OLD_DIARY = "the diary that was there before the restore".freeze
  BACKED_UP_DIARY = "the diary the backup holds".freeze

  test "restoring and then deleting the account leaves no copy of the diary behind" do
    with_install do |root|
      storage = File.join(root, "storage")
      earlier = File.join(storage, "production.sqlite3.before-restore-1700000000")
      File.write(earlier, "the diary before an earlier restore")

      out, err, status = restore(root)
      assert status.success?, err

      kept = Dir.children(storage).grep(/\Aproduction\.sqlite3\.before-restore-\d+\z/) - [ File.basename(earlier) ]
      assert_equal 1, kept.size, "the restore keeps the diary it replaced"
      assert_equal OLD_DIARY, File.read(File.join(storage, kept.first))
      assert_equal BACKED_UP_DIARY, File.read(File.join(storage, "production.sqlite3"))

      left = with_copies_in(snapshots: File.join(root, "none"), backups: File.join(root, "none"),
                            database: storage) { Account.erase! }

      assert_empty left
      assert_empty Dir.children(storage).grep(/before-restore/), "a copy of the diary is still on the disk"
      assert_equal BACKED_UP_DIARY, File.read(File.join(storage, "production.sqlite3")),
                   "the live database is not a copy, and is not the erase's to remove"
      assert_includes out, File.join(storage, kept.first), "and the restore told the person where it was"
    end
  end

  test "the restore says where the old diary is kept, and to delete it once the restore is right" do
    with_install do |root|
      out, err, status = restore(root)

      assert status.success?, err
      kept = out[/^Your old diary is kept as (\S+)\.$/, 1]
      assert_match(%r{/storage/production\.sqlite3\.before-restore-\d+\z}, kept)
      assert File.exist?(kept)
      assert_includes out, "Delete that file once you are sure the restore is right."
    end
  end

  test "a restore into an empty install has no old diary to keep, and says nothing about one" do
    with_install do |root|
      File.delete(File.join(root, "storage/production.sqlite3"))

      out, err, status = restore(root)

      assert status.success?, err
      assert_empty Dir.children(File.join(root, "storage")).grep(/before-restore/)
      assert_not_includes out, "old diary"
    end
  end

  private
    def with_install
      Dir.mktmpdir("diaberry-before-restore") do |root|
        FileUtils.mkdir_p(%w[bin storage backup-contents].map { File.join(root, it) })
        FileUtils.cp(Rails.root.join("bin/restore"), File.join(root, "bin/restore"))
        FileUtils.chmod(0o755, File.join(root, "bin/restore"))
        File.write(File.join(root, "storage/production.sqlite3"), OLD_DIARY)

        File.write(File.join(root, "backup-contents/diaberry.sqlite3"), BACKED_UP_DIARY)
        _, err, status = Open3.capture3("tar", "-C", File.join(root, "backup-contents"),
                                        "-cf", File.join(root, "diaberry-2026-09-01.tar"), "diaberry.sqlite3")
        assert status.success?, err
        yield root
      end
    end

    # As a person runs it: no DATABASE_PATH, so the database is the install's
    # own `storage/production.sqlite3`.
    def restore(root)
      Open3.capture3({ "DATABASE_PATH" => nil, "BACKUP_IDENTITY" => nil },
                     "bash", File.join(root, "bin/restore"), File.join(root, "diaberry-2026-09-01.tar"))
    end
end
