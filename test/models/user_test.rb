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

  test "the first name is what the copy uses" do
    assert_equal "Mia", create_user(name: "Mia Molvik").first_name
  end

  test "the range label is written in the user's own unit" do
    user = create_user(units: "mmol")
    assert_equal "3.9–10.0", user.range_label

    user.update!(units: "mgdl")
    assert_equal "70–180", user.range_label
  end

  test "source_mode defaults to sidecar" do
    user = create_user

    assert_equal "sidecar", user.source_mode
    assert_predicate user, :sidecar?
    assert_not user.default_mode?
    assert_nil user.aid_app
  end

  test "an unknown source_mode is refused" do
    user = create_user

    user.source_mode = "direct"
    assert_not user.valid?
    assert_predicate user.errors[:source_mode], :any?

    error = assert_raises(ActiveRecord::StatementInvalid) do
      User.connection.execute("UPDATE users SET source_mode = 'direct' WHERE id = #{user.id}")
    end
    assert_match(/users_source_mode_is_known/, error.message)
  end

  test "aid_name names the app or says Your AID app" do
    user = create_user(aid_app: "trio")
    assert_equal "Trio", user.aid_label
    assert_equal "Trio", user.aid_name

    user.update!(aid_app: "other")
    assert_equal "Other AID System", user.aid_label
    assert_equal "Your AID app", user.aid_name

    user.update!(aid_app: nil)
    assert_nil user.aid_label
    assert_equal "Your AID app", user.aid_name
  end

  # ---- when you were diagnosed (SPEC §3.1) -----------------------------

  test "diagnosed_on is a date and is encrypted" do
    user = create_user(diagnosed_on: Date.new(2025, 8, 12))

    assert_equal Date.new(2025, 8, 12), user.reload.diagnosed_on

    raw = User.connection.select_value("SELECT diagnosed_on FROM users WHERE id = #{user.id}")
    assert_no_match(/2025/, raw.to_s)
  end

  test "the diagnosed label reads day month year" do
    assert_equal "diagnosed 12 Aug 2025", create_user(diagnosed_on: Date.new(2025, 8, 12)).diagnosed_label
  end

  test "a diagnosis you have not had yet is refused" do
    user = User.new(name: "A", timezone: "UTC", diagnosed_on: Date.current + 1)

    assert_not user.valid?
    assert_predicate user.errors[:diagnosed_on], :any?
  end

  test "not saying when is allowed" do
    user = create_user(diagnosed_on: nil)

    assert_predicate user, :valid?
    assert_nil user.diagnosed_label
  end

  # The migration turns a year into a date, and it has to pick one. January is
  # the honest choice: it is the only part of the year the number tells us.
  test "a year-only diagnosis becomes the first of January" do
    assert_equal Date.new(2025, 1, 1), User.diagnosed_on_from_year(2025)
    assert_nil User.diagnosed_on_from_year(nil)
    assert_nil User.diagnosed_on_from_year(0)
  end
end
