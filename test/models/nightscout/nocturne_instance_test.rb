require "test_helper"

# Nocturne is a .NET rebuild of Nightscout, increasingly common, and it answers
# the same URLs with materially different behaviour: it ignores every date
# filter on entries and treatments, honours `count` up to the whole collection,
# issues `noc_`-prefixed tokens, and adds fields cgm-remote-monitor does not
# send. The document shapes below were taken off a live instance running Trio
# (NIGHTSCOUT-DATA.md, probed 2026-08-25).
#
# The point of this test is that one importer serves both servers, so nothing
# here may special-case Nocturne: everything must fall out of the capability
# probe (SPEC §5.3).
class Nightscout::NocturneInstanceTest < ActiveSupport::TestCase
  URL = "https://nocturne.example.com".freeze
  TOKEN = "noc_test_token_not_a_real_secret".freeze

  NEWEST = Time.utc(2026, 8, 25, 14, 27)
  DAYS = 12
  STEP = 15.minutes

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @connection = @user.create_nightscout_connection!(url: URL, api_secret: TOKEN, status: "ok")
    Nightscout::Backfill.clear_progress
    travel_to NEWEST + 5.minutes

    @entries = build_entries
    @treatments = build_treatments
    @oldest = Time.at(@entries.last["date"] / 1000.0).utc
    stub_the_instance
  end

  teardown { travel_back }

  test "it reaches the whole history even though every date filter is ignored" do
    assert Nightscout::Backfill.new(@connection).run

    # One document per entry, less the invalid ones the server flagged.
    assert_equal @entries.count { it["isValid"] }, GlucoseReading.count
    assert_equal @oldest, GlucoseReading.minimum(:measured_at)
    assert_equal NEWEST, GlucoseReading.maximum(:measured_at)
    assert_equal DAYS + 1, DayStat.count
  end

  test "it works out that neither collection filters by date" do
    capabilities = Nightscout::Capabilities.detect(
      Nightscout::Client.new(url: URL, secret: TOKEN, auth_kind: "token")
    )

    assert capabilities.conclusive?
    assert_not capabilities.entry_dates_filtered?
    assert_not capabilities.treatment_dates_filtered?
    assert_equal Nightscout::Client::ENTRIES_PATH, capabilities.entries_path
  end

  # A `noc_` secret is a token, not an API secret. Guessing wrong still works on
  # a readable instance, which is exactly why it has to be got right here: the
  # mistake would not surface until the instance was locked down.
  test "the token goes in the query string, not the api-secret header" do
    Nightscout::Backfill.new(@connection).run

    assert_requested(:get, %r{#{URL}/api/v1/entries\.json}, at_least_times: 1) do |request|
      CGI.parse(request.uri.query.to_s)["token"] == [ TOKEN ] &&
        request.headers.keys.none? { it.casecmp("api-secret").zero? }
    end
  end

  test "readings the server marked invalid are left out" do
    Nightscout::Backfill.new(@connection).run

    invalid = @entries.reject { it["isValid"] }
    assert_operator invalid.length, :>, 0, "the fixture needs some invalid rows to be a test"

    invalid.each do |document|
      at = Time.at(document["date"] / 1000.0).utc
      assert_nil GlucoseReading.find_by(measured_at: at),
                 "an entry flagged isValid:false was imported anyway"
    end
  end

  # Trio uploads every loop micro-bolus as a plain "Correction Bolus" with no
  # isSMB and no automatic flag, and its temp basals carry basalOrigin
  # "Manual" (NIGHTSCOUT-DATA.md §5).
  test "Trio's loop treatments are read as automated, not as the user dosing" do
    Nightscout::Backfill.new(@connection).run

    assert_equal 0, Treatment.where(kind: "bolus").count,
                 "a loop micro-bolus is not a meal bolus"
    assert_operator Treatment.where(kind: "smb").count, :>, 0
    assert_equal Treatment.temp_basals.count, Treatment.temp_basals.where(automatic: true).count

    carbs = Treatment.carb_entries
    assert_equal 1, carbs.count
    assert_in_delta 10.0, carbs.sum(:carbs), 0.001
  end

  # The whole point: the capability probe carries this, so the same importer
  # serves a normal instance without a Nocturne branch anywhere in it. Comments
  # are stripped first — naming the server in prose is how the reasoning gets
  # explained; naming it in code is the thing that must not happen.
  test "nothing in the importer branches on which server this is" do
    code = Rails.root.glob("app/models/nightscout/*.rb").map { |file|
      file.readlines.reject { it.strip.start_with?("#") }.join
    }.join("\n")

    assert_no_match(/nocturne/i, code,
                    "server support belongs in the capability probe, not in a branch")
  end

  private

  def build_entries
    count = (DAYS * 24 * 60) / (STEP / 60)
    (0...count).map do |i|
      at = NEWEST - (i * STEP)
      mgdl = 90 + (i % 40) * 4
      # Every 97th reading comes back flagged invalid, the way a rejected
      # calibration does.
      valid = (i % 97) != 5
      {
        "_id" => "e#{i}", "date" => (at.to_f * 1000).round, "mills" => (at.to_f * 1000).round,
        "dateString" => at.iso8601(3), "sysTime" => at.iso8601(3),
        "mgdl" => mgdl, "sgv" => mgdl, "mmol" => (mgdl / 18.0182).round(6),
        "direction" => "Flat", "trend" => 4, "type" => "sgv",
        "utcOffset" => 0, "isValid" => valid
      }
    end
  end

  def build_treatments
    rows = []
    (0...(DAYS * 12)).each do |i|
      at = NEWEST - (i * 2).hours
      rows << {
        "_id" => "t#{i}", "identifier" => "t#{i}", "eventType" => "Temp Basal",
        "created_at" => at.iso8601(3), "mills" => (at.to_f * 1000).round,
        "rate" => 0.0, "absolute" => 0.0, "relative" => 0.0, "duration" => 90,
        "temp" => "absolute", "basalOrigin" => "Manual", "enteredBy" => "Trio",
        "insulin" => 0, "carbs" => nil, "utcOffset" => 0
      }
      rows << {
        "_id" => "b#{i}", "identifier" => "b#{i}", "eventType" => "Correction Bolus",
        "created_at" => (at - 30.minutes).iso8601(3),
        "mills" => ((at - 30.minutes).to_f * 1000).round,
        "insulin" => 0.65, "carbs" => nil, "duration" => 0,
        "enteredBy" => "Trio", "utcOffset" => 0
      }
    end
    rows << {
      "_id" => "c1", "identifier" => "c1", "eventType" => "Carb Correction",
      "created_at" => (NEWEST - 2.days).iso8601(3),
      "mills" => ((NEWEST - 2.days).to_f * 1000).round,
      "carbs" => 10, "duration" => 0, "enteredBy" => "Trio", "utcOffset" => 0
    }
    rows.sort_by { -Time.parse(it["created_at"]).to_f }
  end

  # Honours `count`, newest first. Ignores find[date] and find[created_at]
  # entirely — answering 200 the whole time, which is what makes it dangerous.
  def stub_the_instance
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{#{URL}/api/v1/status\.json})
      .to_return(body: { "status" => "ok", "version" => "0.0.0.0" }.to_json, headers: json)
    stub_request(:get, %r{#{URL}/api/v1/profile\.json}).to_return(body: "[]", headers: json)

    [ [ %r{#{URL}/api/v1/entries\.json}, @entries ],
      [ %r{#{URL}/api/v1/treatments\.json}, @treatments ] ].each do |pattern, collection|
      stub_request(:get, pattern).to_return do |request|
        count = CGI.parse(request.uri.query.to_s)["count"].first.to_i
        count = 10 if count.zero?
        { body: collection.first(count).to_json, headers: json }
      end
    end
  end
end
