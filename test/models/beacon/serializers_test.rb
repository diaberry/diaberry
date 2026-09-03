require "test_helper"

# The JSON the two doors hand back: Nightscout's shapes, from our tables
# (SPEC §5.12).
class Beacon::SerializersTest < ActiveSupport::TestCase
  AT = Time.utc(2026, 8, 21, 9, 15, 30)

  setup do
    @user = create_user(timezone: "UTC", units: "mmol")
    Current.user = @user
  end

  test "an entry carries the keys a follower app reads" do
    reading = GlucoseReading.new(measured_at: AT, value_mgdl: 126, trend: "Flat",
                                 device: "Dexcom G7", source_uid: "sgv-#{AT.to_i}",
                                 day: AT.to_date)

    document = Beacon::Serializers::Entries.document(reading)

    assert_equal %w[_id type sgv date dateString sysTime mills direction device utcOffset].sort,
                 document.keys.sort
    assert_equal "sgv-#{AT.to_i}", document["_id"]
    assert_equal "sgv", document["type"]
    assert_equal 126, document["sgv"]
    assert_equal (AT.to_f * 1000).round, document["date"]
    assert_equal document["date"], document["mills"]
    assert_equal "2026-08-21T09:15:30.000Z", document["dateString"]
    assert_equal document["dateString"], document["sysTime"]
    assert_equal 0, document["utcOffset"]
  end

  test "an entry omits a direction and a device it does not have" do
    reading = GlucoseReading.new(measured_at: AT, value_mgdl: 126, source_uid: "x",
                                 day: AT.to_date)

    document = Beacon::Serializers::Entries.document(reading)

    assert_not document.key?("direction")
    assert_not document.key?("device")
  end

  test "a collection is a list in the order it was given" do
    readings = [ 126, 130 ].each_with_index.map do |value, i|
      GlucoseReading.new(measured_at: AT - i.minutes, value_mgdl: value,
                         source_uid: "s#{i}", day: AT.to_date)
    end

    assert_equal [ 126, 130 ], Beacon::Serializers::Entries.collection(readings).map { it["sgv"] }
  end

  test "a treatment serialises raw verbatim plus the normalised fields" do
    treatment = Treatment.new(
      occurred_at: AT, day: AT.to_date, kind: "carbs", carbs: 42.0,
      label: "Carb Correction", source_uid: "UUID-1",
      raw: { "eventType" => "Carb Correction", "carbs" => 42, "enteredBy" => "Trio",
             "notes" => "lunch", "identifier" => "UUID-1" }
    )

    document = Beacon::Serializers::Treatments.document(treatment)

    assert_equal "lunch", document["notes"], "everything the client sent comes back"
    assert_equal "Trio", document["enteredBy"]
    assert_equal "UUID-1", document["identifier"]
    assert_equal "UUID-1", document["_id"]
    assert_equal "2026-08-21T09:15:30.000Z", document["created_at"]
    assert_equal 42.0, document["carbs"]
    assert_nil document["insulin"]
    assert document.key?("insulin"), "Nightscout serves the key with a null, so clients can read it"
    assert_equal 0, document["utcOffset"]
  end

  test "a treatment keeps a utcOffset the client sent" do
    treatment = Treatment.new(occurred_at: AT, day: AT.to_date, kind: "bolus", insulin: 4.0,
                              source_uid: "b1", raw: { "eventType" => "Bolus", "utcOffset" => 120 })

    assert_equal 120, Beacon::Serializers::Treatments.document(treatment)["utcOffset"]
  end

  # A row the reclassification pass rewrote is a new `kind` and five filled
  # columns over the same document, so the read door answers exactly what it
  # answered before (SPEC §5.6, §5.12). Nothing here reads `label`, which on
  # an adjustment is a preset's name rather than the eventType.
  test "a reclassified adjustment still echoes its document verbatim" do
    document = JSON.parse(
      Rails.root.join("test/fixtures/files/adjustments/loop/override.json").read
    )
    Treatment.import([ { occurred_at: AT, day: AT.to_date, kind: "other",
                         label: "Temporary Override", duration_min: 90.0,
                         source_uid: "old-override", raw: document } ])
    before = Beacon::Serializers::Treatments.document(Treatment.sole)

    Diaberry::ReclassifyAdjustments.run!

    row = Treatment.sole
    assert_equal "override", row.kind
    assert_equal "🌙 Sleep", row.label
    assert_equal before, Beacon::Serializers::Treatments.document(row)
    assert_equal 0.8, before["insulinNeedsScaleFactor"]
    assert_equal [ 100, 120 ], before["correctionRange"]
  end

  test "a treatment with no raw document still answers" do
    treatment = Treatment.new(occurred_at: AT, day: AT.to_date, kind: "bolus", insulin: 4.0,
                              label: "Meal Bolus", source_uid: "b2")

    document = Beacon::Serializers::Treatments.document(treatment)

    assert_equal "Meal Bolus", document["eventType"]
    assert_equal 4.0, document["insulin"]
    assert_nil document["carbs"]
  end

  test "devicestatus and profile are handed back exactly as they arrived" do
    stored = { "_id" => "ds-1", "device" => "Trio", "openaps" => { "iob" => { "iob" => 1.2 } } }
    row = Struct.new(:document).new(stored)

    assert_equal stored, Beacon::Serializers::Devicestatus.document(row)
    assert_equal stored, Beacon::Serializers::Profile.document(row)
  end

  test "status carries the user's units and range as Nightscout spells them" do
    now = Time.utc(2026, 8, 21, 12, 0)

    document = Beacon::Serializers::Status.document(@user, version: "2.0.0", now: now)

    assert_equal "ok", document["status"]
    assert_equal "Diaberry", document["name"]
    assert_equal "2.0.0", document["version"]
    assert_equal "2026-08-21T12:00:00.000Z", document["serverTime"]
    assert_equal (now.to_f * 1000).round, document["serverTimeEpoch"]
    assert document["apiEnabled"]
    assert_not document["careportalEnabled"]

    settings = document["settings"]
    assert_equal "mmol", settings["units"]
    assert_equal({ "bgHigh" => 250, "bgTargetTop" => 180, "bgTargetBottom" => 70, "bgLow" => 54 },
                 settings["thresholds"])
    # The follower's app owns alarms; Diaberry serves data and raises none.
    assert_equal [ false ] * 6,
                 settings.values_at("alarmUrgentHigh", "alarmHigh", "alarmLow", "alarmUrgentLow",
                                    "alarmTimeagoWarn", "alarmTimeagoUrgent")
    assert_includes settings["enable"], "iob"
    assert_nil document["authorized"]
    assert_equal "loaded", document["runtimeState"]
  end

  test "status spells mg/dL the way Nightscout does" do
    @user.update!(units: "mgdl", low_mgdl: 80.0, high_mgdl: 160.0)

    settings = Beacon::Serializers::Status.document(@user, version: "2.0.0", now: Time.current)["settings"]

    assert_equal "mg/dl", settings["units"]
    assert_equal 80, settings["thresholds"]["bgTargetBottom"]
    assert_equal 160, settings["thresholds"]["bgTargetTop"]
  end
end
