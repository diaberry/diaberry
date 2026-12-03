require "test_helper"

# The paging walk, exercised where it is hardest: devicestatus, where the loop
# uploads in bursts and a page boundary regularly lands in the middle of one
# (lib/reference/NIGHTSCOUT-DATA.md §4, SPEC §5.8).
class Nightscout::ImporterTest < ActiveSupport::TestCase
  URL = "https://mia-cgm.example.com".freeze

  FROM = Time.utc(2026, 8, 25, 0, 0)
  TO = Time.utc(2026, 8, 26, 0, 0)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @connection = @user.create_nightscout_connection!(url: URL, api_secret: "secret", status: "ok")
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(body: "[]", headers: json)
  end

  # Three documents share the timestamp the first page ends on. Asking the next
  # page for `$lt oldest` would drop the two that did not fit; asking for
  # `$lt oldest + 1s` re-fetches all three and the unique index absorbs it.
  test "documents sharing a page boundary timestamp are all imported, once each" do
    boundary = Time.utc(2026, 8, 25, 12, 0)
    collection = [
      status_doc(boundary + 10.minutes, "a1"),
      status_doc(boundary + 5.minutes, "a2"),
      status_doc(boundary, "b1"),
      status_doc(boundary, "b2"),
      status_doc(boundary, "b3"),
      status_doc(boundary - 5.minutes, "c1")
    ]

    # A server that honours the window and caps every page at four documents,
    # so the first page ends part-way through the burst at `boundary`.
    served = []
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return do |request|
      served << page_for(request, collection, cap: 4)
      { body: served.last.to_json, headers: json }
    end

    imported = importer.import_on_board(from: FROM, to: TO)

    assert_equal collection.length, OnBoardSample.count
    assert_equal collection.map { it["_id"] }.sort, OnBoardSample.pluck(:source_uid).sort
    assert_operator served.length, :>, 1, "the fixture needs more than one page to be a test"
    # The first page stopped inside the burst; b3 only arrives because the
    # next page's upper bound was widened past the boundary second.
    assert_not_includes served.first.map { it["_id"] }, "b3"
    assert_includes served.second.map { it["_id"] }, "b3"
    assert_equal collection.length, imported
  end

  test "a page of nothing but one repeated timestamp does not loop forever" do
    at = Time.utc(2026, 8, 25, 12, 0)
    page = Array.new(4) { status_doc(at, "same-#{it}") }
    calls = 0
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return do
      calls += 1
      { body: page.to_json, headers: json }
    end

    importer.import_on_board(from: FROM, to: TO)

    assert_operator calls, :<=, 2
    assert_equal 4, OnBoardSample.count
  end

  # A server that ignored the window would otherwise import its newest page
  # into every window of the backfill — harmless, because of the upsert, but
  # wasteful and misleading about what a window actually held.
  test "documents outside the window are dropped even if the server sent them" do
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json})
      .to_return(body: [ status_doc(Time.utc(2026, 8, 25, 12), "inside"),
                         status_doc(Time.utc(2026, 8, 30, 12), "after"),
                         status_doc(Time.utc(2026, 8, 20, 12), "before") ].to_json,
                 headers: json)

    imported = importer.import_on_board(from: FROM, to: TO)

    assert_equal 1, imported
    assert_equal [ "inside" ], OnBoardSample.pluck(:source_uid)
  end

  test "the samples counter is its own, not the treatments one" do
    stub_one_page([ status_doc(Time.utc(2026, 8, 25, 12), "one") ])

    subject = importer
    subject.import_on_board(from: FROM, to: TO)

    # The overlap asks for the boundary second twice, so the documents the
    # server handed over outnumber the samples stored. What matters is that
    # neither number lands in the entries or treatments tally.
    assert_operator subject.samples_seen, :>=, 1
    assert_equal 1, subject.samples_imported
    assert_equal 1, OnBoardSample.count
    assert_equal 0, subject.treatments_seen
    assert_equal 0, subject.entries_seen
  end

  # day_stats reads nothing from this table, so a window of samples on its own
  # gives no day a reason to be recomputed.
  test "importing samples touches no days" do
    stub_one_page([ status_doc(Time.utc(2026, 8, 25, 12), "one") ])

    subject = importer
    subject.import_on_board(from: FROM, to: TO)

    assert_empty subject.touched_days
  end

  # The sync moves its on-board mark only past a window the instance answered
  # for (SPEC §5.5), so the importer has to say which kind of "no documents"
  # it got: nothing there, or nothing heard.
  test "an answer, empty or not, is not a failure" do
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(body: "[]", headers: json)
    subject = importer

    assert_equal 0, subject.import_on_board(from: FROM, to: TO)
    assert_not subject.on_board_failed?
  end

  test "a 404 is an answer: the instance does not serve devicestatus" do
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(status: 404)
    subject = importer

    assert_equal 0, subject.import_on_board(from: FROM, to: TO)
    assert_not subject.on_board_failed?
  end

  test "a timeout, a 5xx and a refused secret are not answers" do
    [ -> { stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_timeout },
      -> { stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(status: 503) },
      -> { stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(status: 401) } ].each do |arrange|
      arrange.call
      subject = importer

      assert_equal 0, subject.import_on_board(from: FROM, to: TO)
      assert subject.on_board_failed?
    end
  end

  test "the flag is about the last call, not the first one that failed" do
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return({ status: 500 }, { body: "[]", headers: json })
    subject = importer

    subject.import_on_board(from: FROM, to: TO)
    assert subject.on_board_failed?

    subject.import_on_board(from: FROM, to: TO)
    assert_not subject.on_board_failed?
  end

  private

  def importer
    Nightscout::Importer.new(@connection, user: @user,
                                          capabilities: Nightscout::Capabilities.assuming)
  end

  # A server that honours the window, newest first, capped at `cap`.
  def page_for(request, collection, cap:)
    query = CGI.parse(request.uri.query.to_s)
    lower = query["find[created_at][$gte]"].first&.then { Time.parse(it) }
    upper = query["find[created_at][$lt]"].first&.then { Time.parse(it) }
    collection.select { |document|
      at = Time.parse(document["created_at"])
      (lower.nil? || at >= lower) && (upper.nil? || at < upper)
    }.first(cap)
  end

  def stub_one_page(collection)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return do |request|
      { body: page_for(request, collection, cap: 1000).to_json, headers: json }
    end
  end

  def json = { "Content-Type" => "application/json" }

  def status_doc(at, id)
    { "_id" => id, "device" => "Trio", "created_at" => at.utc.iso8601(3),
      "openaps" => { "iob" => { "iob" => 1.2, "basaliob" => -0.3, "bolusiob" => 1.5 },
                     "suggested" => { "COB" => 0 } } }
  end
end
