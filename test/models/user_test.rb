require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "a second account is impossible" do
    create_user

    error = assert_raises(ActiveRecord::RecordNotSaved) { create_user(name: "Someone Else") }
    assert_match(/exactly one account/, error.message)
    assert_equal 1, User.count
  end

  test "identifying fields are encrypted at rest" do
    user = create_user(name: "Mia Molvik", date_of_birth: Date.new(2001, 3, 14))

    raw = User.connection.select_one("SELECT name, date_of_birth FROM users WHERE id = #{user.id}")

    assert_not_equal "Mia Molvik", raw["name"]
    assert_no_match(/Molvik/, raw["name"])
    assert_no_match(/2001/, raw["date_of_birth"].to_s)
    assert_equal "Mia Molvik", user.reload.name
    assert_equal Date.new(2001, 3, 14), user.date_of_birth
  end

  test "a webauthn handle is generated once" do
    user = create_user

    assert user.webauthn_id.present?
    original = user.webauthn_id
    user.update!(name: "Mia M")
    assert_equal original, user.reload.webauthn_id
  end

  test "age is worked out in the user's own timezone" do
    user = create_user(date_of_birth: Date.new(2001, 3, 14), timezone: "Europe/Oslo")
    Current.user = user

    travel_to Time.utc(2026, 3, 13, 12) do
      assert_equal 24, user.age
    end
    travel_to Time.utc(2026, 3, 15, 12) do
      assert_equal 25, user.age
    end
  end

  test "no date of birth means no age" do
    assert_nil create_user(date_of_birth: nil).age
  end

  test "the range needs a full mmol of daylight between its ends" do
    user = User.new(name: "A", units: "mmol", low_mgdl: 90.0, high_mgdl: 100.0, timezone: "UTC")

    assert_not user.valid?
    assert_includes user.errors[:high_mgdl].join, "1.0 mmol/L"
  end

  test "range ends outside the offered bounds are refused" do
    too_low = User.new(name: "A", units: "mmol", low_mgdl: 40.0, high_mgdl: 180.0, timezone: "UTC")
    assert_not too_low.valid?
    assert_predicate too_low.errors[:low_mgdl], :any?

    too_high = User.new(name: "A", units: "mmol", low_mgdl: 70.0, high_mgdl: 300.0, timezone: "UTC")
    assert_not too_high.valid?
    assert_predicate too_high.errors[:high_mgdl], :any?
  end

  test "the clinic default range is valid" do
    assert_predicate User.new(name: "A", units: "mmol", low_mgdl: 70.0, high_mgdl: 180.0, timezone: "UTC"), :valid?
  end

  test "a date of birth in the future is refused" do
    user = User.new(name: "A", timezone: "UTC", date_of_birth: Date.current + 1)

    assert_not user.valid?
    assert_predicate user.errors[:date_of_birth], :any?
  end

  test "only the offered diabetes types are accepted" do
    assert_predicate User.new(name: "A", timezone: "UTC", diabetes_type: "lada"), :valid?
    assert_not User.new(name: "A", timezone: "UTC", diabetes_type: "type-one").valid?
  end

  test "the first name is what the copy uses" do
    assert_equal "Mia", create_user(name: "Mia Molvik").first_name
  end

  test "the range label is written in the user's own unit" do
    user = create_user(units: "mmol")
    assert_equal "3.9–10.0", user.range_label

    user.update!(units: "mgdl")
    assert_equal "70–180", user.range_label
  end
end
