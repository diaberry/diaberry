require "test_helper"
require Rails.root.join("db/migrate/20260930120000_read_weighted_average_as_a_number")

# A sheet written while Weighted Average of TDD still had a switch holds a
# pair; the row is a plain per cent now and reads a number.
class Therapy::WeightedAverageMigrationTest < ActiveSupport::TestCase
  setup do
    Current.user = create_user(aid_app: "trio")
    @sheet = Therapy::Sheet.current
    @setting = @sheet.setting("algo/wtdd")
  end

  def migrate
    migration = ReadWeightedAverageAsANumber.new
    migration.suppress_messages { migration.up }
  end

  test "a saved pair becomes the number under it, switch or no switch" do
    @setting.update!(state: "own", data: { "on" => true, "val" => 50 })

    migrate

    assert_equal 0.5, @setting.reload.data
    assert_equal "own", @setting.state
  end

  test "the log's old and new values are turned the same way" do
    entry = @sheet.entries.create!(
      kind: "change", setting_key: "algo/wtdd", setting_name: "Weighted Average of TDD",
      changed_on: Date.current, old_value: JSON.dump({ "on" => false, "val" => 35 }),
      new_value: JSON.dump({ "on" => true, "val" => 65 })
    )

    migrate

    assert_equal 0.35, entry.reload.old_data
    assert_equal 0.65, entry.new_data
  end

  test "a number is left alone, so running it twice changes nothing" do
    @setting.update!(state: "own", data: 0.4)

    migrate
    migrate

    assert_equal 0.4, @setting.reload.data
  end
end
