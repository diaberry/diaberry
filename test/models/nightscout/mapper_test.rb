require "test_helper"

class Nightscout::MapperTest < ActiveSupport::TestCase
  TZ = "Europe/Oslo".freeze

  def reading(document) = Nightscout::Mapper.reading(document, timezone: TZ)
  def treatment(document) = Nightscout::Mapper.treatment(document, timezone: TZ)
  def on_board(document) = Nightscout::Mapper.on_board_sample(document, timezone: TZ)

  # The verified shape, trimmed from a real Trio document off the owner's
  # instance (NIGHTSCOUT-DATA.md §4). The forecasts and the free-text `reason`
  # are the bulk of the real thing and none of Diaberry's business.
  def trio_document(**overrides)
    {
      "_id" => "68ac1f2e9a1b3c4d5e6f7a8b", "device" => "Trio",
      "created_at" => "2026-08-25T13:57:31.211Z", "mills" => 1_787_666_251_211,
      "openaps" => {
        "iob" => { "iob" => -0.412, "basaliob" => -0.688, "bolusiob" => 0.276,
                   "timestamp" => "2026-08-25T13:57:30Z" },
        "suggested" => { "IOB" => -0.41, "COB" => 0, "timestamp" => "2026-08-25T13:57:30Z" },
        "enacted" => { "IOB" => -0.41, "COB" => 0 },
        "cob" => 0
      },
      "pump" => { "reservoir" => 112.5, "battery" => { "percent" => 80 } },
      "uploader" => { "battery" => 67 }
    }.merge(overrides)
  end

  test "an sgv entry becomes a reading, with the day taken in the user's timezone" do
    # 2026-08-18 22:30 UTC is already the 19th in Oslo
    row = reading("_id" => "abc", "date" => Time.utc(2026, 8, 18, 22, 30).to_f * 1000,
                  "sgv" => 142, "direction" => "Flat")

    assert_equal 142, row[:value_mgdl]
    assert_equal "Flat", row[:trend]
    # Never the `_id`: the key is the second the CGM measured (SPEC §5.6).
    assert_equal "sgv-#{Time.utc(2026, 8, 18, 22, 30).to_i}", row[:source_uid]
    assert_equal Date.new(2026, 8, 19), row[:day]
  end

  test "entries without an sgv are skipped" do
    assert_nil reading("_id" => "cal", "date" => 1_000_000, "mbg" => 120)
    assert_nil reading("_id" => "cal", "date" => 1_000_000, "sgv" => nil)
  end

  test "an entry with an ISO dateString still lands" do
    row = reading("_id" => "iso", "dateString" => "2026-08-18T10:00:00Z", "sgv" => 100)

    assert_equal Time.utc(2026, 8, 18, 10), row[:measured_at]
  end

  # SPEC §5.6, one case per row of the mapping table.
  test "meal, correction, snack and combo boluses all map to bolus" do
    [ "Meal Bolus", "Bolus", "Correction Bolus", "Snack Bolus", "Combo Bolus" ].each do |event|
      row = treatment("_id" => event, "created_at" => "2026-08-18T08:00:00Z",
                      "eventType" => event, "insulin" => 6.5, "carbs" => 45)

      assert_equal "bolus", row[:kind], event
      assert_equal 6.5, row[:insulin]
      assert_equal 45.0, row[:carbs]
      assert_equal event, row[:label]
      assert_not row[:automatic]
    end
  end

  test "an SMB event maps to smb and counts as automated" do
    row = treatment("_id" => "s", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "SMB", "insulin" => 0.25)

    assert_equal "smb", row[:kind]
    assert row[:automatic]
  end

  test "a bolus flagged automatic or isSMB maps to smb" do
    flagged = treatment("_id" => "a", "created_at" => "2026-08-18T08:00:00Z",
                        "eventType" => "Bolus", "insulin" => 0.3, "automatic" => true)
    marked = treatment("_id" => "b", "created_at" => "2026-08-18T08:00:00Z",
                       "eventType" => "Bolus", "insulin" => 0.3, "isSMB" => true)

    assert_equal "smb", flagged[:kind]
    assert_equal "smb", marked[:kind]
  end

  test "a temp basal takes its rate from rate or absolute" do
    from_rate = treatment("_id" => "t1", "created_at" => "2026-08-18T08:00:00Z",
                          "eventType" => "Temp Basal", "rate" => 1.35, "duration" => 30)
    from_absolute = treatment("_id" => "t2", "created_at" => "2026-08-18T08:00:00Z",
                              "eventType" => "Temp Basal", "absolute" => 0.9, "duration" => 30)

    assert_equal "temp_basal", from_rate[:kind]
    assert_equal 1.35, from_rate[:rate]
    assert_equal 30.0, from_rate[:duration_min]
    assert_equal 0.9, from_absolute[:rate]
  end

  # Trio uploads every one of its micro-boluses as a plain "Correction Bolus"
  # with no isSMB flag. Read literally that is 40 manual corrections a day.
  test "a carb-free correction from a closed loop is that loop's own doing" do
    row = treatment("_id" => "smb", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Correction Bolus", "insulin" => 0.55,
                    "carbs" => 0, "enteredBy" => "Trio")

    assert_equal "smb", row[:kind]
    assert row[:automatic]
  end

  test "every closed-loop uploader is recognised, not just Trio" do
    %w[openaps Loop AAPS AndroidAPS Trio].each do |uploader|
      row = treatment("_id" => uploader, "created_at" => "2026-08-18T08:00:00Z",
                      "eventType" => "Correction Bolus", "insulin" => 0.4,
                      "enteredBy" => uploader)

      assert_equal "smb", row[:kind], uploader
    end
  end

  test "a meal bolus through the loop is still the person's own" do
    row = treatment("_id" => "meal", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Meal Bolus", "insulin" => 6.5, "carbs" => 45,
                    "enteredBy" => "Trio")

    assert_equal "bolus", row[:kind]
    assert_not row[:automatic]
  end

  # A closed loop caps its own doses at a couple of units, so a big one is a
  # person deciding to eat even when the loop delivered it.
  test "a large carb-free bolus through the loop is still the person's own" do
    row = treatment("_id" => "big", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Correction Bolus", "insulin" => 7.5,
                    "carbs" => 0, "enteredBy" => "Trio")

    assert_equal "bolus", row[:kind]
    assert_not row[:automatic]
  end

  test "the ceiling sits at three units" do
    under = treatment("_id" => "u", "created_at" => "2026-08-18T08:00:00Z",
                      "eventType" => "Correction Bolus", "insulin" => 3.0,
                      "carbs" => 0, "enteredBy" => "Trio")
    over = treatment("_id" => "o", "created_at" => "2026-08-18T08:00:00Z",
                     "eventType" => "Correction Bolus", "insulin" => 3.1,
                     "carbs" => 0, "enteredBy" => "Trio")

    assert_equal "smb", under[:kind]
    assert_equal "bolus", over[:kind]
  end

  test "a carb-free correction from a person stays manual" do
    row = treatment("_id" => "hand", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Correction Bolus", "insulin" => 2.0,
                    "enteredBy" => "Mia")

    assert_equal "bolus", row[:kind]
    assert_not row[:automatic]
  end

  test "a temp basal from a loop uploader is automated" do
    %w[openaps loop AAPS AndroidAPS Trio].each do |uploader|
      row = treatment("_id" => uploader, "created_at" => "2026-08-18T08:00:00Z",
                      "eventType" => "Temp Basal", "rate" => 1.0, "duration" => 30,
                      "enteredBy" => uploader)

      assert row[:automatic], "#{uploader} should read as automated"
    end
  end

  test "a temp basal entered by a person is not automated" do
    row = treatment("_id" => "manual", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Temp Basal", "rate" => 1.0, "duration" => 30,
                    "enteredBy" => "Mia")

    assert_not row[:automatic]
  end

  test "a carb correction carries grams only" do
    row = treatment("_id" => "c", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Carb Correction", "carbs" => 15)

    assert_equal "carbs", row[:kind]
    assert_equal 15.0, row[:carbs]
    assert_nil row[:insulin]
  end

  test "anything else carrying insulin is defensively a bolus" do
    row = treatment("_id" => "x", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Something New", "insulin" => 2.0)

    assert_equal "bolus", row[:kind]
  end

  test "anything else is kept as other, with the document preserved" do
    document = { "_id" => "x", "created_at" => "2026-08-18T08:00:00Z",
                 "eventType" => "Sensor Start", "notes" => "new sensor" }
    row = treatment(document)

    assert_equal "other", row[:kind]
    assert_equal document, row[:raw]
  end

  test "a note becomes a note" do
    row = treatment("_id" => "n", "created_at" => "2026-08-18T08:00:00Z", "eventType" => "Note")

    assert_equal "note", row[:kind]
  end

  test "a profile document becomes a basal schedule in minutes from midnight" do
    row = Nightscout::Mapper.basal_profile(
      "_id" => "p1", "startDate" => "2026-01-01T00:00:00Z", "defaultProfile" => "Default",
      "store" => { "Default" => { "timezone" => TZ, "basal" => [
        { "time" => "00:00", "value" => 0.75 },
        { "time" => "06:30", "value" => 1.15 },
        { "timeAsSeconds" => 43_200, "value" => 0.9 }
      ] } }
    )

    assert_equal "p1", row[:source_uid]
    assert_equal [ { "minutes" => 0, "rate" => 0.75 },
                   { "minutes" => 390, "rate" => 1.15 },
                   { "minutes" => 720, "rate" => 0.9 } ], row[:schedule]
  end

  test "a profile with no basal array is skipped" do
    assert_nil Nightscout::Mapper.basal_profile("store" => { "Default" => {} })
  end

  # ---- devicestatus (SPEC §5.8), one case per row of the mapping table ----

  test "a devicestatus document becomes a sample of what the loop had on board" do
    row = on_board(trio_document)

    assert_equal Time.utc(2026, 8, 25, 13, 57, 31, 211_000), row[:sampled_at]
    assert_equal Date.new(2026, 8, 25), row[:day]
    assert_in_delta(-0.412, row[:iob], 0.0001)
    assert_in_delta(-0.688, row[:basal_iob], 0.0001)
    assert_in_delta 0.276, row[:bolus_iob], 0.0001
    assert_in_delta 0.0, row[:cob], 0.0001
    assert_equal "Trio", row[:device]
    assert_equal "68ac1f2e9a1b3c4d5e6f7a8b", row[:source_uid]
  end

  test "the day is taken in the user's timezone, like every other row" do
    # 22:30 UTC is already tomorrow in Oslo.
    row = on_board(trio_document("created_at" => "2026-08-25T22:30:00Z"))

    assert_equal Date.new(2026, 8, 26), row[:day]
  end

  test "mills and date stand in for a missing created_at" do
    # An epoch in milliseconds, so the fraction is a float rather than exact.
    expected = Time.utc(2026, 8, 25, 13, 57, 31, 211_000)

    row = on_board(trio_document.except("created_at"))
    assert_in_delta expected.to_f, row[:sampled_at].to_f, 0.001

    row = on_board(trio_document.except("created_at", "mills")
                                .merge("date" => 1_787_666_251_211))
    assert_in_delta expected.to_f, row[:sampled_at].to_f, 0.001
  end

  test "a document with no timestamp at all is skipped" do
    assert_nil on_board(trio_document.except("created_at", "mills"))
  end

  # `iob.iob` is the state; suggested and enacted are two decisions taken at
  # two moments and disagree in 43% of documents (NIGHTSCOUT-DATA.md §4).
  test "the net figure is read off iob.iob, not off suggested or enacted" do
    row = on_board(trio_document("openaps" => {
      "iob" => { "iob" => 1.5 },
      "suggested" => { "IOB" => 9.9 },
      "enacted" => { "IOB" => 8.8 }
    }))

    assert_in_delta 1.5, row[:iob], 0.0001
  end

  # Unverified — NIGHTSCOUT-DATA.md §10. Read from Loop's documented upload
  # format; the code path exists so an iOS Loop user is not left with nothing.
  test "the Loop shape is read where openaps is absent" do
    row = on_board("_id" => "loop-1", "device" => "loop://iPhone",
                   "created_at" => "2026-08-25T13:57:31Z",
                   "loop" => { "iob" => { "iob" => 2.4 }, "cob" => { "cob" => 31.0 } })

    assert_in_delta 2.4, row[:iob], 0.0001
    assert_in_delta 31.0, row[:cob], 0.0001
    assert_nil row[:basal_iob]
    assert_equal "loop://iPhone", row[:device]
  end

  # Loop's own `IOBStatus` carries `iob` and `basaliob` and no `bolusiob`
  # (NightscoutKit `Models/IOBStatus.swift`), so the split it does send is
  # taken and the half it does not is left alone rather than worked out - the
  # numbers on this row are the loop's, never ours (SPEC §5.8).
  test "Loop's own basal IOB is taken where it sends one" do
    row = on_board("_id" => "loop-2", "device" => "loop://iPhone",
                   "created_at" => "2026-08-25T13:57:31Z",
                   "loop" => { "iob" => { "iob" => -0.35, "basaliob" => -0.8 },
                               "cob" => { "cob" => 12.0 } })

    assert_in_delta(-0.35, row[:iob], 0.0001)
    assert_in_delta(-0.8, row[:basal_iob], 0.0001)
    assert_nil row[:bolus_iob], "Loop sends no bolusiob and nothing here invents one"
  end

  # Unverified — NIGHTSCOUT-DATA.md §10. Some OpenAPS rigs upload the block as
  # an array of forecast points, index 0 being now.
  test "an array-form openaps.iob is read at index zero" do
    row = on_board(trio_document("openaps" => {
      "iob" => [ { "iob" => 3.1, "basaliob" => 0.4 }, { "iob" => 2.8 } ]
    }))

    assert_in_delta 3.1, row[:iob], 0.0001
    assert_in_delta 0.4, row[:basal_iob], 0.0001
  end

  # A pump reporting its reservoir, or an uploader its battery, is not a
  # statement that no insulin is on board.
  test "a document carrying no insulin on board is skipped, not stored as zero" do
    assert_nil on_board("_id" => "pump-only", "created_at" => "2026-08-25T13:57:31Z",
                        "pump" => { "reservoir" => 112.5 },
                        "uploader" => { "battery" => 67 })
    assert_nil on_board(trio_document("openaps" => { "suggested" => { "IOB" => 1.2 } }))
  end

  test "carbs on board fall back through suggested, enacted and the top level" do
    from_suggested = on_board(trio_document("openaps" => {
      "iob" => { "iob" => 1.0 }, "suggested" => { "COB" => 12 },
      "enacted" => { "COB" => 7 }, "cob" => 3
    }))
    assert_in_delta 12.0, from_suggested[:cob], 0.0001

    from_enacted = on_board(trio_document("openaps" => {
      "iob" => { "iob" => 1.0 }, "enacted" => { "COB" => 7 }, "cob" => 3
    }))
    assert_in_delta 7.0, from_enacted[:cob], 0.0001

    from_top = on_board(trio_document("openaps" => { "iob" => { "iob" => 1.0 }, "cob" => 3 }))
    assert_in_delta 3.0, from_top[:cob], 0.0001
  end

  test "carbs on board stay nil when the document says nothing about them" do
    row = on_board(trio_document("openaps" => { "iob" => { "iob" => 1.0 } }))

    assert_nil row[:cob]
    assert_in_delta 1.0, row[:iob], 0.0001
  end

  test "identifier stands in for a missing _id, and a timestamp for neither" do
    row = on_board(trio_document.except("_id").merge("identifier" => "v3-id"))
    assert_equal "v3-id", row[:source_uid]

    row = on_board(trio_document.except("_id"))
    assert_equal "ds-1787666251211", row[:source_uid]
  end

  # ---- identity (SPEC §5.6) --------------------------------------------

  # The same document arrives twice during a mode switch, once from the loop and
  # once through Nightscout, carrying a different `_id` each time. The key has
  # to be something the client itself decides, or the day would hold it twice.

  test "entries are keyed on their second, never on _id" do
    at = Time.utc(2026, 8, 21, 9, 15)
    direct = { "sgv" => 126, "date" => (at.to_f * 1000).round, "type" => "sgv" }
    through_nightscout = direct.merge("_id" => "66c7f0a91b2c3d4e5f6a7b8c")

    assert_equal "sgv-#{at.to_i}", uid(direct)
    assert_equal "sgv-#{at.to_i}", uid(through_nightscout)
  end

  test "a reading carries the device that sent it" do
    at = Time.utc(2026, 8, 21, 9, 15)
    row = Nightscout::Mapper.reading({ "sgv" => 126, "date" => (at.to_f * 1000).round,
                                       "device" => "Dexcom G7" }, timezone: "UTC")

    assert_equal "Dexcom G7", row[:device]
    assert_nil Nightscout::Mapper.reading({ "sgv" => 126, "date" => (at.to_f * 1000).round },
                                          timezone: "UTC")[:device]
  end

  # Trio's `id` is its own field, not Nightscout's `_id`, so Nightscout never
  # promotes it to `identifier` and neither do we - both paths fall through to
  # the time and the event type, and land on the same key.
  test "a Trio treatment with an id and no _id is keyed on created_at and eventType" do
    document = { "id" => "6E1F0F04-6C0F-4E9B-9A6E-1B1F0D2C3A44", "eventType" => "Note",
                 "notes" => "Trio connected", "created_at" => "2026-08-21T09:15:00.000Z" }

    assert_equal "tr-1787303700000-note", treatment_uid(document)
  end

  test "a Loop override's UUID _id becomes the identifier and the key" do
    document = pair("loop_override")["direct"]

    assert_equal "F0E1D2C3-B4A5-6978-8A9B-0C1D2E3F4A5B", treatment_uid(document)
  end

  test "a Loop carb entry is keyed on syncIdentifier" do
    document = pair("loop_carbs")["direct"]

    assert_equal "A1B2C3D4-5566-7788-99AA-BBCCDDEEFF00", treatment_uid(document)
  end

  test "the same treatment through Nightscout and through the door share one key" do
    %w[trio_carbs loop_carbs loop_override].each do |name|
      documents = pair(name)

      assert_equal treatment_uid(documents["direct"]), treatment_uid(documents["through_nightscout"]),
                   "#{name} must be one row whichever path it arrived by"
    end
  end

  test "normalize_client_id! moves a UUID _id" do
    document = { "_id" => "F0E1D2C3-B4A5-6978-8A9B-0C1D2E3F4A5B", "eventType" => "Note" }

    Nightscout::Mapper.normalize_client_id!(document)

    assert_equal "F0E1D2C3-B4A5-6978-8A9B-0C1D2E3F4A5B", document["identifier"]
    assert_not document.key?("_id")

    # A real ObjectId is Nightscout's own and stays where it is.
    minted = { "_id" => "66c7f0a91b2c3d4e5f6a7b8c", "eventType" => "Note" }
    Nightscout::Mapper.normalize_client_id!(minted)
    assert_equal "66c7f0a91b2c3d4e5f6a7b8c", minted["_id"]
    assert_nil minted["identifier"]

    # An identifier already set is not overwritten.
    both = { "_id" => "AAAA-BBBB", "identifier" => "kept", "eventType" => "Note" }
    Nightscout::Mapper.normalize_client_id!(both)
    assert_equal "kept", both["identifier"]
  end

  private

  def uid(document) = Nightscout::Mapper.reading(document, timezone: "UTC")[:source_uid]

  def treatment_uid(document)
    Nightscout::Mapper.treatment(document.dup, timezone: "UTC")[:source_uid]
  end

  def pair(name)
    JSON.parse(Rails.root.join("test/fixtures/files/beacon/overlap/#{name}.json").read)
  end
end
