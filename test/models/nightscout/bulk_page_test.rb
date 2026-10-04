require "test_helper"

# The path taken when a server ignores date filters
# (lib/reference/NIGHTSCOUT-DATA.md §2): there is no window to ask for, so one
# page of the newest documents is fetched and sliced in Ruby. What is tested
# here is the *size* of that page — it is chosen by how far back the window
# reaches, not by who is calling, so a routine sync costs a small page and a
# backfill grows to the large one exactly once (SPEC §5.4).
class Nightscout::BulkPageTest < ActiveSupport::TestCase
  URL = "https://nocturne.example.com".freeze

  NEWEST = Time.utc(2026, 8, 25, 14, 27)
  STEP = 5.minutes

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @connection = @user.create_nightscout_connection!(
      url: URL, api_secret: "secret", status: "ok", auth_kind: "api_secret"
    )
    Nightscout::Backfill.clear_progress
    travel_to NEWEST + 5.minutes
  end

  teardown { travel_back }

  test "a routine sync asks for a small page and stops there" do
    stub_the_instance(entries: 4_000, treatments: 2_000)
    @connection.update!(last_synced_at: 10.hours.ago)

    assert Nightscout::Sync.new(@connection, capabilities: unfiltered).run

    assert_asked :entries, counts: [ Nightscout::Importer::SYNC_ENTRIES ]
    assert_asked :treatments, counts: [ Nightscout::Importer::SYNC_TREATMENTS ]

    # And the slice still does its job: only the window landed, not the page.
    from = 10.hours.ago - Nightscout::Sync::OVERLAP
    assert_equal @entries.count { at(it) >= from }, GlucoseReading.count
    assert_equal @treatments.count { at(it) >= from }, Treatment.count
  end

  # "Refresh now" after a fortnight offline. The small page cannot reach the
  # start of that window, so the large one is fetched — once, and every later
  # window reuses it.
  test "a window the small page cannot reach gets the large page, once" do
    stub_the_instance(entries: 4_000, treatments: 2_000)
    @connection.update!(last_synced_at: 20.days.ago)

    assert Nightscout::Sync.new(@connection, capabilities: unfiltered).run

    assert_asked :entries, counts: [ Nightscout::Importer::SYNC_ENTRIES,
                                     Nightscout::Importer::BULK_ENTRIES ]
    assert_asked :treatments, counts: [ Nightscout::Importer::SYNC_TREATMENTS,
                                        Nightscout::Importer::BULK_TREATMENTS ]

    from = 20.days.ago - Nightscout::Sync::OVERLAP
    assert_equal @entries.count { at(it) >= from }, GlucoseReading.count
    assert_equal @treatments.count { at(it) >= from }, Treatment.count
  end

  # A page shorter than `count` asked for is the server saying it has nothing
  # older, whatever the window wanted (lib/reference/NIGHTSCOUT-DATA.md §2, §8).
  # Asking again at the larger size would return the same documents.
  test "a page shorter than asked for is the end of the collection" do
    stub_the_instance(entries: 200, treatments: 40)
    @connection.update!(last_synced_at: 30.days.ago)

    assert Nightscout::Sync.new(@connection, capabilities: unfiltered).run

    assert_asked :entries, counts: [ Nightscout::Importer::SYNC_ENTRIES ]
    assert_asked :treatments, counts: [ Nightscout::Importer::SYNC_TREATMENTS ]
    assert_equal 200, GlucoseReading.count
    assert_equal 40, Treatment.count
  end

  # The backfill walks thirteen windows and the page is fetched for the first
  # of them; the twelve after it are sliced out of what is already in hand.
  # A deeper target than the two-week default, so there are windows to reuse it
  # across.
  test "a backfill grows the page once and reuses it for every window" do
    stub_the_instance(entries: 4_000, treatments: 2_000)

    assert Nightscout::Backfill.new(@connection, capabilities: unfiltered, target_days: 90).run

    assert_asked :entries, counts: [ Nightscout::Importer::SYNC_ENTRIES,
                                     Nightscout::Importer::BULK_ENTRIES ]
    assert_asked :treatments, counts: [ Nightscout::Importer::SYNC_TREATMENTS,
                                        Nightscout::Importer::BULK_TREATMENTS ]
    assert_equal @entries.length, GlucoseReading.count
    assert_equal @treatments.length, Treatment.count
  end

  private

  # A server that ignores every date filter and honours `count`, newest first —
  # the Nocturne shape (lib/reference/NIGHTSCOUT-DATA.md §2).
  def stub_the_instance(entries:, treatments:)
    @entries = build(entries) { |i, at| { "_id" => "e#{i}", "date" => (at.to_f * 1000).round, "sgv" => 120 } }
    @treatments = build(treatments, step: 15.minutes) { |i, at|
      { "_id" => "t#{i}", "created_at" => at.iso8601(3), "eventType" => "Meal Bolus", "insulin" => 1.0 }
    }
    @asked = Hash.new { |hash, key| hash[key] = [] }

    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{#{URL}/api/v1/profile\.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus\.json}).to_return(body: "[]", headers: json)

    { entries: @entries, treatments: @treatments }.each do |collection, documents|
      stub_request(:get, %r{#{URL}/api/v1/#{collection}\.json}).to_return do |request|
        count = CGI.parse(request.uri.query.to_s)["count"].first.to_i
        @asked[collection] << count
        { body: documents.first(count).to_json, headers: json }
      end
    end
  end

  def build(count, step: STEP)
    (0...count).map { |i| yield(i, NEWEST - (i * step)) }
  end

  def at(document)
    Nightscout::Mapper.entry_time(document) || Nightscout::Mapper.treatment_time(document)
  end

  def assert_asked(collection, counts:)
    assert_equal counts, @asked[collection],
                 "#{collection} should have been asked for #{counts.inspect}"
  end

  # The probe is not what is under test here, and its own requests would be
  # counted with the rest.
  def unfiltered
    Nightscout::Capabilities.assuming(entry_dates_filtered: false,
                                      treatment_dates_filtered: false)
  end
end
