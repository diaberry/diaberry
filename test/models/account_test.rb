require "test_helper"
require "tmpdir"

# The one irreversible thing that can be done to the account (SPEC §6.5). What
# it promises on screen is that Diaberry is empty again, so what is asked here
# is whether it is.
class AccountTest < ActiveSupport::TestCase
  def every_model
    Rails.application.eager_load!
    ApplicationRecord.descendants.reject(&:abstract_class?)
  end

  # The list this replaced held eighteen models, and the seven it missed were
  # some of the most personal rows there are: the Therapy sheet, every
  # experiment, every ignored pattern and every home and trip.
  test "erasing leaves nothing behind" do
    seed_one_of_everything

    # The seed has to cover every model, or a model added later would pass
    # this test by being empty to begin with.
    assert_empty every_model.select { it.count.zero? }.map(&:name),
                 "seed_one_of_everything holds no row of these"

    Account.erase!

    assert_empty every_model.reject { it.count.zero? }.map(&:name),
                 "these still hold rows after the erase"
  end

  test "the list is reachable, and dev:reset reads the same one" do
    assert_same Account::ERASED_IN_ORDER, Diaberry::DevReset::MODELS
  end

  # A fresh install starts counting from one; ids that carried on from the old
  # account would say how much was in it (SPEC §6.5).
  test "ids start from one again for every table that was erased" do
    seed_one_of_everything
    assert_operator Tag.create!(name: "Late").id, :>, 1

    Account.erase!

    assert_equal 1, Tag.create!(name: "First").id
    assert_equal 1, User.create!(name: "Someone new", timezone: "UTC").id
  end

  # The backfill's progress used to be the one thing deleted. The cache also
  # holds the chase marker, the refiling flag and the upload-failure counts.
  test "the whole cache goes, not one key of it" do
    seed_one_of_everything
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY, { state: "running" })
    Rails.cache.write("something:else", "left over")

    Account.erase!

    assert_nil Rails.cache.read(Nightscout::Backfill::PROGRESS_KEY)
    assert_nil Rails.cache.read("something:else")
  end

  # Full copies of the diary are not a delete (SPEC §6.5, §13.3). All three
  # directories are temporary ones: this deletes files, and the real `storage/`
  # is not to be pointed at by a test.
  test "the snapshots, the backup archives and the diary a restore set aside go with the account" do
    seed_one_of_everything
    Dir.mktmpdir("diaberry-erase") do |root|
      snapshots = Pathname(root).join("snapshots").tap(&:mkpath)
      backups = Pathname(root).join("backups").tap(&:mkpath)
      storage = Pathname(root).join("storage").tap(&:mkpath)
      copies = [ snapshots.join("production.sqlite3"), snapshots.join("production_queue.sqlite3"),
                 backups.join("diaberry-2026-09-01.tar.age"), backups.join("diaberry-2026-09-02.tar"),
                 storage.join("production.sqlite3.before-restore-1765123456") ]
      unrelated = [ snapshots.join("README.txt"), backups.join("kept.tar.age"), Pathname(root).join("production.sqlite3"),
                    storage.join("production.sqlite3") ]
      (copies + unrelated).each { it.write("x") }

      left = with_copies_in(snapshots: snapshots, backups: backups, database: storage) { Account.erase! }

      assert_empty left
      assert_empty copies.select(&:exist?)
      assert_equal unrelated, unrelated.select(&:exist?), "an unrelated file was taken"
    end
  end

  test "a copy that could not be removed is what erase! hands back" do
    skip "root can delete anything, so nothing here would stay" if Process.uid.zero?

    seed_one_of_everything
    Dir.mktmpdir("diaberry-erase") do |root|
      backups = Pathname(root).join("backups").tap(&:mkpath)
      backups.join("diaberry-2026-09-01.tar.age").write("x")
      backups.chmod(0o555)

      left = with_copies_in(snapshots: Pathname(root).join("none"), backups: backups) { Account.erase! }

      assert_equal [ "backups/diaberry-2026-09-01.tar.age" ], left
      assert_equal 0, User.count, "the rows are gone whatever happened to the files"
    ensure
      backups.chmod(0o755)
    end
  end

  # What a running job asks. Ids start from one again, so the id says nothing:
  # the account made a moment after an erase has the same one.
  test "an account made after the erase is not the one a running job was for" do
    old = create_user
    assert_not Account.gone?(old)

    Account.erase!
    assert Account.gone?(old)

    fresh = create_user
    assert_equal old.id, fresh.id
    assert Account.gone?(old), "the new account is not the one that job began under"
    assert_not Account.gone?(fresh)
    assert_not Account.gone?(nil), "no account was ever asked about, so none is gone"
  end
end
