require "test_helper"

# The pragmas SPEC §11.4 depends on are Rails defaults plus the pragmas: block
# in database.yml. They have been lost once before, to an initializer that
# overrode SQLite3Adapter#configure_connection and skipped the adapter's own
# setup — this pins them so that cannot happen silently again.
class SqlitePragmasTest < ActiveSupport::TestCase
  def pragma(name)
    ActiveRecord::Base.connection.raw_connection.execute("PRAGMA #{name}").first.values.first
  end

  test "the database runs in WAL mode" do
    assert_equal "wal", pragma("journal_mode")
  end

  test "foreign keys are enforced" do
    assert_equal 1, pragma("foreign_keys")
  end

  test "synchronous is NORMAL" do
    assert_equal 1, pragma("synchronous")
  end

  test "the custom pragmas from database.yml apply" do
    assert_equal 268435456, pragma("mmap_size")
    assert_equal 2, pragma("temp_store") # MEMORY
  end
end
