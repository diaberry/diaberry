require "test_helper"

# Rows imported before the identity rules were settled carry Nightscout's own
# `_id` as their key. The same document arriving through the write door would
# key differently and land twice, so the old rows are rewritten once
# (SPEC §5.6).
class Diaberry::RekeyTest < ActiveSupport::TestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @at = Time.utc(2026, 8, 21, 9, 15)
  end

  test "readings and treatments are rekeyed in place" do
    GlucoseReading.import([ { measured_at: @at, value_mgdl: 126, day: @at.to_date,
                              source_uid: "66c7f0a91b2c3d4e5f6a7b8c" } ])
    Treatment.import([ { occurred_at: @at, day: @at.to_date, kind: "carbs", carbs: 42.0,
                         source_uid: "66c7f0a91b2c3d4e5f6a7b8d",
                         raw: { "_id" => "66c7f0a91b2c3d4e5f6a7b8d",
                                "identifier" => "6E1F0F04-6C0F-4E9B-9A6E-1B1F0D2C3A44",
                                "eventType" => "Carb Correction", "carbs" => 42,
                                "created_at" => @at.iso8601(3) } } ])

    Diaberry::Rekey.run!

    assert_equal "sgv-#{@at.to_i}", GlucoseReading.sole.source_uid
    assert_equal "6E1F0F04-6C0F-4E9B-9A6E-1B1F0D2C3A44", Treatment.sole.source_uid
  end

  test "a treatment with no raw document is left alone" do
    Treatment.import([ { occurred_at: @at, day: @at.to_date, kind: "bolus", insulin: 4.0,
                         source_uid: "hand-made" } ])

    Diaberry::Rekey.run!

    assert_equal "hand-made", Treatment.sole.source_uid
  end

  test "a collision keeps one row" do
    # Two readings in the same second: two rows before, one key after.
    GlucoseReading.import([
      { measured_at: @at, value_mgdl: 126, day: @at.to_date, source_uid: "aaa" },
      { measured_at: @at, value_mgdl: 128, day: @at.to_date, source_uid: "bbb" }
    ])
    # And a treatment the loop re-posted under two Nightscout ids.
    raw = { "identifier" => "SAME-UUID", "eventType" => "Carb Correction", "carbs" => 42,
            "created_at" => @at.iso8601(3) }
    Treatment.import([
      { occurred_at: @at, day: @at.to_date, kind: "carbs", carbs: 42.0,
        source_uid: "one", raw: raw },
      { occurred_at: @at, day: @at.to_date, kind: "carbs", carbs: 42.0,
        source_uid: "two", raw: raw }
    ])

    Diaberry::Rekey.run!

    assert_equal 1, GlucoseReading.count
    assert_equal 126, GlucoseReading.sole.value_mgdl, "the lower id survives"
    assert_equal 1, Treatment.count
    assert_equal "SAME-UUID", Treatment.sole.source_uid
  end

  test "a second run changes nothing" do
    GlucoseReading.import([ { measured_at: @at, value_mgdl: 126, day: @at.to_date,
                              source_uid: "66c7f0a91b2c3d4e5f6a7b8c" } ])
    Diaberry::Rekey.run!
    before = GlucoseReading.sole.attributes.slice("id", "source_uid")

    Diaberry::Rekey.run!

    assert_equal before, GlucoseReading.sole.attributes.slice("id", "source_uid")
    assert_equal 1, GlucoseReading.count
  end
end
