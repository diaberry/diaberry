require "test_helper"

# Everything an AID uploads, landing in the same tables the Sidecar sync writes
# to (SPEC §5.10). The fixtures are shaped exactly as Trio and Loop send them.
class Beacon::IntakeTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 12, 30)

  setup do
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    @credential, = UploadCredential.mint!(claimed: true)
    travel_to NOW
  end

  teardown { travel_back }

  # ---- entries ---------------------------------------------------------

  test "Trio entries land as readings keyed on the second" do
    echoed = intake { it.entries(fixture("trio/entries")) }

    assert_equal 2, GlucoseReading.count
    assert_equal [ "sgv-1787303700", "sgv-1787304000" ], GlucoseReading.order(:measured_at).pluck(:source_uid)
    assert_equal [ 126, 131 ], GlucoseReading.order(:measured_at).pluck(:value_mgdl)
    assert_equal "sgv-1787303700", echoed.first["_id"]
  end

  test "a Loop mbg entry is echoed but not stored" do
    echoed = intake { it.entries(fixture("loop/entries")) }

    assert_equal 1, GlucoseReading.count, "a fingerstick is not a sensor reading"
    assert_equal 2, echoed.length, "and it is still answered for"
    assert_equal "mbg-1787303760", echoed.last["_id"]
    assert_equal "loop://Mia's iPhone", GlucoseReading.sole.device
  end

  test "the echo has the request's length and order" do
    documents = fixture("trio/entries")

    echoed = intake { it.entries(documents) }

    assert_equal documents.length, echoed.length
    assert_equal documents.map { it["sgv"] }, echoed.map { it["sgv"] }
    echoed.each do |document|
      assert document["_id"].present?
      assert_equal 0, document["utcOffset"]
      # Rewritten to UTC with milliseconds, the way Nightscout does.
      assert_match(/\d{3}Z\z/, document["dateString"])
      assert_equal document["dateString"], document["sysTime"]
    end
  end

  # ---- devicestatus ----------------------------------------------------

  test "a Trio devicestatus without created_at is stamped now and lands as a sample and a ring-buffer row" do
    document = fixture("trio/devicestatus")
    assert_not document.key?("created_at"), "the fixture is what Trio actually sends"

    echoed = intake { it.devicestatus(document) }

    sample = OnBoardSample.sole
    assert_in_delta 3.421, sample.iob, 0.0001
    assert_in_delta(-0.412, sample.basal_iob, 0.0001)
    assert_in_delta 18.0, sample.cob, 0.0001
    assert_equal NOW, sample.sampled_at

    stored = DeviceStatusDocument.sole
    assert_equal NOW, stored.recorded_at
    assert_equal "Trio", stored.device
    assert_equal 132.5, stored.document.dig("pump", "reservoir")

    assert_equal 1, echoed.length
    assert echoed.first["_id"].present?
    assert_equal "2026-08-21T12:30:00.000Z", echoed.first["created_at"]
  end

  test "a Loop devicestatus feeds loop.iob and loop.cob" do
    intake { it.devicestatus(fixture("loop/devicestatus")) }

    sample = OnBoardSample.sole
    assert_in_delta 1.85, sample.iob, 0.0001
    assert_in_delta 24.0, sample.cob, 0.0001
    assert_equal "loop://Mia's iPhone", sample.device
    assert_equal [ 118, 116, 113, 110 ],
                 DeviceStatusDocument.sole.document.dig("loop", "predicted", "values")
  end

  test "an upload tells the credential what device it came from" do
    intake { it.devicestatus(fixture("trio/devicestatus")) }

    assert_equal "Trio", @credential.reload.last_upload_device
    assert_not_nil @credential.last_upload_at
  end

  # ---- profiles --------------------------------------------------------

  test "a Trio profile with units mg/dl stores the whole document and derives the schedule" do
    intake { it.profiles(fixture("trio/profile")) }

    profile = BasalProfile.sole
    assert_equal [ { "minutes" => 0, "rate" => 0.6 }, { "minutes" => 720, "rate" => 0.85 } ],
                 profile.schedule
    assert_equal "mg/dl", profile.document["units"]
    assert_equal 9, profile.document.dig("store", "default", "carbratio", 0, "value")
  end

  test "a Loop profile with no basal array stores an empty schedule" do
    intake { it.profiles(fixture("loop/profile")) }

    profile = BasalProfile.sole
    assert_equal [], profile.schedule
    assert_equal 52, profile.document.dig("store", "Default", "sens", 0, "value")
    assert_equal 4, profile.document.dig("loopSettings", "maximumBasalRatePerHour")
  end

  # ---- treatments ------------------------------------------------------

  test "a Loop temp basal re-posted with the same syncIdentifier is one row with the new duration" do
    documents = fixture("loop/treatments")
    intake { it.treatments(documents) }

    again = documents.map(&:dup)
    again[1] = again[1].merge("duration" => 45)
    intake { it.treatments(again) }

    assert_equal 3, Treatment.count
    temp = Treatment.find_by(source_uid: "pump://temp-2026-08-21T12:05:00Z")
    assert_in_delta 45.0, temp.duration_min, 0.0001
  end

  test "a Loop override re-posted with the same _id is one row" do
    documents = fixture("loop/treatments")
    intake { it.treatments(documents) }
    intake { it.treatments(documents.map(&:dup)) }

    assert_equal 3, Treatment.count
    assert Treatment.exists?(source_uid: "F0E1D2C3-B4A5-6978-8A9B-0C1D2E3F4A5B")
  end

  # Trio's own cancel is not a DELETE: it uploads a second `Temporary Target`
  # with the same `created_at` and the minutes that actually ran. Both key on
  # the time and the event type, so the upsert leaves one row — the shorter one
  # (SPEC §5.6, lib/reference/BEACON-DATA.md, "Adjustments on the wire").
  test "a cancelled Trio temporary target is one row with the shorter duration" do
    intake { it.treatments([ adjustment("trio/temp_target") ]) }
    assert_equal 1, Treatment.count

    intake { it.treatments([ adjustment("trio/temp_target_cancelled") ]) }

    assert_equal 1, Treatment.count
    row = Treatment.sole
    assert_equal "temp_target", row.kind
    assert_equal "Walk", row.label
    assert_in_delta 22.0, row.duration_min, 0.0001
    assert_in_delta 144.0, row.target_low, 0.0001
  end

  test "a Loop override shortened to its real length is one row" do
    intake { it.treatments([ adjustment("loop/override") ]) }
    intake { it.treatments([ adjustment("loop/override_shortened") ]) }

    assert_equal 1, Treatment.count
    row = Treatment.sole
    assert_equal "override", row.kind
    assert_in_delta 25.0, row.duration_min, 0.0001
    assert_in_delta 80.0, row.percentage, 0.0001
  end

  # A document marked invalid stores nothing and is still answered for: Loop
  # reads an echo of the wrong length as a failed upload and re-sends the batch.
  test "an invalid AndroidAPS treatment is echoed but not stored" do
    echoed = intake do
      it.treatments([ adjustment("aaps/temp_target_activity"),
                      adjustment("aaps/temp_target_invalid") ])
    end

    assert_equal 2, echoed.length
    assert_equal 1, Treatment.count
    assert_equal "Activity", Treatment.sole.label
  end

  test "a treatment with no created_at is stamped now" do
    echoed = intake { it.treatments([ { "eventType" => "Note", "notes" => "Trio connected" } ]) }

    assert_equal NOW, Treatment.sole.occurred_at
    assert_equal "2026-08-21T12:30:00.000Z", echoed.first["created_at"]
  end

  # ---- deletes ---------------------------------------------------------

  test "delete by Trio's find[id][$eq] removes the carb row" do
    intake { it.treatments(fixture("trio/treatments")) }
    assert_equal 2, Treatment.count

    deleted = intake do
      it.delete_treatments(query({ "find" => { "id" => { "$eq" => "6E1F0F04-6C0F-4E9B-9A6E-1B1F0D2C3A44" } } },
                                 collection: :treatments))
    end

    assert_equal 1, deleted
    assert_equal 1, Treatment.count
    assert_nil Treatment.find_by(kind: "carbs")
  end

  test "delete by created_at $eq removes the override" do
    intake { it.treatments(fixture("loop/treatments")) }

    deleted = intake do
      it.delete_treatments(query({ "find" => { "created_at" => { "$eq" => "2026-08-21T18:30:00Z" } } },
                                 collection: :treatments))
    end

    assert_equal 1, deleted
    assert_nil Treatment.find_by(source_uid: "F0E1D2C3-B4A5-6978-8A9B-0C1D2E3F4A5B")
  end

  test "delete by _id removes the row it was filed under" do
    intake { it.treatments(fixture("loop/treatments")) }

    deleted = intake { it.delete_treatment_by_id("A1B2C3D4-5566-7788-99AA-BBCCDDEEFF00") }

    assert_equal 1, deleted
    assert_equal 2, Treatment.count
  end

  test "delete entries by dateString inside $or" do
    intake { it.entries(fixture("trio/entries")) }

    deleted = intake do
      it.delete_entries(query({ "find" => { "$or" => {
        "0" => { "id" => { "$eq" => "nothing-we-know" } },
        "1" => { "dateString" => { "$eq" => "2026-08-21T09:15:00.000Z" } }
      } } }, collection: :entries))
    end

    assert_equal 1, deleted
    assert_equal [ 131 ], GlucoseReading.pluck(:value_mgdl)
  end

  test "a delete that matches nothing removes nothing" do
    intake { it.treatments(fixture("trio/treatments")) }

    deleted = intake do
      it.delete_treatments(query({ "find" => { "enteredBy" => "Trio" } }, collection: :treatments))
    end

    assert_equal 0, deleted, "never a mass delete"
    assert_equal 2, Treatment.count
  end

  # ---- what a write costs ----------------------------------------------

  test "touched days are recomputed once" do
    intake do
      it.entries(fixture("trio/entries"))
      it.treatments(fixture("trio/treatments"))
    end

    assert_equal 1, DayStat.count
    stat = DayStat.sole
    assert_equal Date.new(2026, 8, 21), stat.day
    assert_equal 2, stat.readings_count
    assert_in_delta 42.0, stat.carbs_g, 0.0001
  end

  test "the first accepted upload starts the overlap when a connection is reading" do
    connection = @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    intake { it.entries(fixture("trio/entries")) }

    assert_in_delta 7.days.from_now, connection.reload.read_until, 5
  end

  private

  def intake(&block)
    subject = Beacon::Intake.new(user: @user, credential: @credential)
    result = block.call(subject)
    subject.finish!
    result
  end

  def query(params, collection:) = Beacon::Query.parse(params, collection: collection)

  def fixture(name)
    JSON.parse(Rails.root.join("test/fixtures/files/beacon/#{name}.json").read)
  end

  def adjustment(name)
    JSON.parse(Rails.root.join("test/fixtures/files/adjustments/#{name}.json").read)
  end
end
