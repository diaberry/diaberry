require "test_helper"

# Nocturne is a .NET rebuild of Nightscout, increasingly common, and it answers
# the same URLs with materially different behaviour: it ignores every date
# filter on entries and treatments, honours `count` up to the whole collection,
# issues `noc_`-prefixed tokens, and adds fields cgm-remote-monitor does not
# send. The document shapes below match those of a real instance running Trio
# (lib/reference/NIGHTSCOUT-DATA.md).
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
    @device_status = build_device_status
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

    # And it reaches it in one page per collection, not one per window. Both
    # collections here are shorter than the sync-sized page asks for, which is
    # this server saying it has nothing older
    # (lib/reference/NIGHTSCOUT-DATA.md §2, §8), so the large tier is never
    # needed at all.
    assert_equal [ Nightscout::Importer::SYNC_ENTRIES ], page_requests(:entries)
    assert_equal [ Nightscout::Importer::SYNC_TREATMENTS ], page_requests(:treatments)
  end

  # The trap the five-minute poll would otherwise walk into: against a server
  # that ignores date filters, every run fetches a newest-N page whole. At the
  # sync-sized page that is ~400 KB × 288 runs a day of the same documents. A
  # window that only reaches back a quarter of an hour asks for a page to
  # match (SPEC §5.5).
  test "a fast poll asks for a page the size of its window, not the sync page" do
    @connection.update!(last_synced_at: NEWEST)

    Nightscout::Sync.new(@connection, depth: :fast).run

    assert_includes @asked[:entries], Nightscout::Importer::FAST_ENTRIES
    assert_includes @asked[:treatments], Nightscout::Importer::FAST_TREATMENTS
    assert_empty @asked[:entries].select { it >= Nightscout::Importer::SYNC_ENTRIES },
                 "a fifteen-minute window pulled the sync-sized page anyway"
    assert_empty @asked[:treatments].select { it >= Nightscout::Importer::SYNC_TREATMENTS },
                 "a fifteen-minute window pulled the sync-sized page anyway"
  end

  # The rung is decided by the window, not by who asked for it: a sweep, or a
  # poll after an outage, reaches back further than the small page covers.
  test "a deep sweep still takes the sync-sized page" do
    @connection.update!(last_synced_at: NEWEST)

    Nightscout::Sync.new(@connection, depth: :deep).run

    assert_equal [ Nightscout::Importer::SYNC_ENTRIES ], page_requests(:entries)
    assert_equal [ Nightscout::Importer::SYNC_TREATMENTS ], page_requests(:treatments)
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
  # "Manual" (lib/reference/NIGHTSCOUT-DATA.md §5).
  test "Trio's loop treatments are read as automated, not as the user dosing" do
    Nightscout::Backfill.new(@connection).run

    assert_equal 0, Treatment.where(kind: "bolus").count,
                 "a loop micro-bolus is not a meal bolus"
    assert_operator Treatment.where(kind: "smb").count, :>, 0
    assert_equal Treatment.temp_basals.count, Treatment.temp_basals.where(automatic: true).count

    carbs = Treatment.where(kind: "carbs")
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

  # devicestatus is the one collection this server does filter, and the only
  # one where a window means what it says (lib/reference/NIGHTSCOUT-DATA.md §2).
  test "what the loop had on board is imported, negatives and all" do
    Nightscout::Backfill.new(@connection).run

    assert_equal @device_status.length, OnBoardSample.count,
                 "every document should have landed exactly once"

    negatives = OnBoardSample.where(iob: ...0).count
    assert_operator negatives, :>, 0, "the loop's net IOB goes below zero and must survive"
    share = negatives.to_f / OnBoardSample.count
    assert_in_delta 0.27, share, 0.05, "about a quarter of a real day is negative"
  end

  test "documents sharing a timestamp are two samples, not one" do
    Nightscout::Backfill.new(@connection).run

    shared = @device_status.group_by { it["created_at"] }.select { |_, docs| docs.length > 1 }
    assert_operator shared.length, :>, 0, "the fixture needs colliding timestamps to be a test"

    assert_equal @device_status.map { it["_id"] }.uniq.length, OnBoardSample.count
    assert_equal OnBoardSample.count, OnBoardSample.distinct.count(:source_uid)
  end

  test "a second run leaves the samples exactly as they were" do
    Nightscout::Backfill.new(@connection).run
    before = OnBoardSample.count

    Nightscout::Backfill.new(@connection).run

    assert_equal before, OnBoardSample.count
  end

  test "the basal component the local arithmetic could never see is kept" do
    Nightscout::Backfill.new(@connection).run

    with_basal = OnBoardSample.where.not(basal_iob: nil)
    assert_equal OnBoardSample.count, with_basal.count
    assert_operator with_basal.where(basal_iob: ...0).count, :>, 0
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

  # The Trio shape from lib/reference/NIGHTSCOUT-DATA.md §4, at the cadence
  # observed there: two documents per loop cycle, uploaded seconds apart and
  # sometimes sharing a timestamp exactly, with the net IOB below zero about 27%
  # of the time. Trimmed of `predBGs` and `reason`, which Diaberry stores
  # nothing from.
  #
  # Only the last few days: the instance keeps devicestatus for about a month
  # while its treatments reach back further, so most windows of the backfill
  # find nothing here (lib/reference/NIGHTSCOUT-DATA.md §8).
  ON_BOARD_DAYS = 3
  ON_BOARD_STEP = 10.minutes

  def build_device_status
    rows = []
    cycles = (ON_BOARD_DAYS * 24 * 60) / (ON_BOARD_STEP / 60)
    (0...cycles).each do |i|
      at = NEWEST - (i * ON_BOARD_STEP)
      # A negative stretch in every cycle of 11, which comes out near the 27%
      # measured live — a zero temp running the net figure into insulin debt.
      negative = (i % 11) < 3
      basal = negative ? -0.4 - (i % 5) * 0.12 : 0.18 + (i % 5) * 0.05
      bolus = negative ? 0.05 * (i % 4) : 1.2 + (i % 7) * 0.3
      # Two documents per cycle: the second a few seconds later, except every
      # fifth burst where both carry the identical timestamp.
      [ 0, (i % 5).zero? ? 0 : 4 ].each_with_index do |offset, n|
        stamp = at + offset.seconds
        rows << {
          "_id" => "ds#{i}-#{n}", "identifier" => "ds#{i}-#{n}", "device" => "Trio",
          "created_at" => stamp.iso8601(3), "mills" => (stamp.to_f * 1000).round,
          "utcOffset" => 0,
          "openaps" => {
            "iob" => { "iob" => (basal + bolus).round(3), "basaliob" => basal.round(3),
                       "bolusiob" => bolus.round(3), "timestamp" => stamp.iso8601 },
            "suggested" => { "IOB" => (basal + bolus).round(2), "COB" => i % 13,
                             "timestamp" => stamp.iso8601 },
            "enacted" => { "IOB" => (basal + bolus).round(2), "COB" => i % 13 },
            "cob" => i % 13
          },
          "pump" => { "reservoir" => 112.5, "battery" => { "percent" => 80 } },
          "uploader" => { "battery" => 67 }
        }
      end
    end
    rows.sort_by { -Time.parse(it["created_at"]).to_f }
  end

  # How big a page each request asked for, per collection. The capability
  # probe's handful of documents are in here too, which is why the assertions
  # look only at requests asking for a page-sized `count`.
  def page_requests(collection)
    @asked[collection].select { it >= Nightscout::Importer::SYNC_TREATMENTS }
  end

  # Honours `count`, newest first. Ignores find[date] and find[created_at]
  # entirely — answering 200 the whole time, which is what makes it dangerous.
  def stub_the_instance
    @asked = Hash.new { |sizes, collection| sizes[collection] = [] }
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{#{URL}/api/v1/status\.json})
      .to_return(body: { "status" => "ok", "version" => "0.0.0.0" }.to_json, headers: json)
    stub_request(:get, %r{#{URL}/api/v1/profile\.json}).to_return(body: "[]", headers: json)

    { entries: @entries, treatments: @treatments }.each do |name, collection|
      stub_request(:get, %r{#{URL}/api/v1/#{name}\.json}).to_return do |request|
        count = CGI.parse(request.uri.query.to_s)["count"].first.to_i
        @asked[name] << count
        count = 10 if count.zero?
        { body: collection.first(count).to_json, headers: json }
      end
    end

    # Unlike the two above, this one honours the window — the difference this
    # server actually makes, and why devicestatus is always fetched filtered.
    stub_request(:get, %r{#{URL}/api/v1/devicestatus\.json}).to_return do |request|
      query = CGI.parse(request.uri.query.to_s)
      count = query["count"].first.to_i
      count = 10 if count.zero?
      from = query["find[created_at][$gte]"].first
      to = query["find[created_at][$lt]"].first
      inside = @device_status.select do |document|
        at = Time.parse(document["created_at"])
        (from.nil? || at >= Time.parse(from)) && (to.nil? || at < Time.parse(to))
      end
      { body: inside.first(count).to_json, headers: json }
    end
  end
end
