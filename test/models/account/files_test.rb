require "test_helper"

# The promise is about the file on disk, not about what a query finds (SPEC
# §6.5). A row that was deleted can still sit in a free page of the database
# file, or in the write-ahead log beside it, until the file is rewritten and the
# log checkpointed, so this reads the bytes.
#
# Not transactional, on purpose: `VACUUM` cannot run inside a transaction and
# every other test runs in one, where `Account.vacuum!` says it skipped and
# proves nothing about the file. This one commits, so it cleans up after itself.
class Account::FilesTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  # Plain-text columns, so a copy of the file that still held them would show
  # them to anyone with `strings`. The encrypted ones would not prove anything.
  MARKERS = %w[zzmarker-tag-7f3a zzmarker-report-7f3a zzmarker-rule-7f3a].freeze

  teardown { Diaberry::DevReset.call }

  # The database file and its log, the two places a deleted row can hide.
  def raw_bytes
    path = Rails.root.join(ActiveRecord::Base.connection_pool.db_config.database).to_s
    [ path, "#{path}-wal" ].filter_map { File.binread(it) if File.exist?(it) }.join
  end

  test "no marker survives in the database file or its write-ahead log" do
    today = seed_one_of_everything && Current.today
    Tag.create!(name: MARKERS[0])
    Report.create!(title: MARKERS[1], preset: "clinic", sections: Report::PRESETS["clinic"],
                   period_start: today - 13, period_end: today)
    PatternMute.ignore!(MARKERS[2])

    # Without this the test could pass by never having written them.
    before = raw_bytes
    MARKERS.each { assert_includes before, it, "#{it} was never on disk, so its absence proves nothing" }

    Account.erase!

    after = raw_bytes
    MARKERS.each { assert_not_includes after, it, "#{it} is still in the file after the erase" }
    assert_equal 0, User.count
  end

  # A VACUUM that fell over would be logged and carried past, and the file
  # would be as full as before. Nothing in the erase says so out loud.
  test "the erase says nothing about having skipped the vacuum or the checkpoint" do
    seed_one_of_everything
    logged = StringIO.new
    logger = ActiveSupport::Logger.new(logged)
    was = Rails.logger
    Rails.logger = logger

    Account.erase!

    assert_no_match(/skipped|incomplete/, logged.string)
  ensure
    Rails.logger = was
  end

  # Production keeps the cache and the queue in files of their own
  # (`config/database.yml`), and a deleted row hides in those exactly as it does
  # in the diary's. Development and test have one file, so the two are given
  # theirs here, for the length of the test, and put back.
  test "the cache and the queue are tidied too when they are files of their own" do
    Dir.mktmpdir("diaberry-files") do |dir|
      files = { SolidCache::Record => "#{dir}/cache.sqlite3", SolidQueue::Record => "#{dir}/queue.sqlite3" }

      begin
        files.each do |record, path|
          record.establish_connection(adapter: "sqlite3", database: path)
          record.with_connection do |connection|
            connection.execute("CREATE TABLE notes (body TEXT)")
            connection.execute("INSERT INTO notes VALUES ('#{MARKERS[0]}-#{File.basename(path)}')")
            connection.execute("DELETE FROM notes")
          end
        end
        on_disk = ->(path) { [ path, "#{path}-wal" ].filter_map { File.binread(it) if File.exist?(it) }.join }

        files.each_value do |path|
          assert_includes on_disk.call(path), "#{MARKERS[0]}-#{File.basename(path)}", "nothing to tidy in #{path}"
        end

        Account.vacuum!

        files.each_value do |path|
          assert_not_includes on_disk.call(path), "#{MARKERS[0]}-#{File.basename(path)}",
                              "#{File.basename(path)} still holds what was deleted from it"
        end
      ensure
        files.each_key(&:remove_connection)
      end
    end

    assert_equal ActiveRecord::Base.connection_pool.db_config.database,
                 SolidCache::Record.connection_pool.db_config.database, "the cache did not go back to its own place"
  end
end
