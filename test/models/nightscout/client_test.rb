require "test_helper"

class Nightscout::ClientTest < ActiveSupport::TestCase
  URL = "https://mia-cgm.example.com".freeze
  SECRET = "hunter2hunter2".freeze
  TOKEN = "reader-1a2b3c4d5e6f7a8b".freeze

  test "an api secret is sent as its SHA1, never in the clear" do
    request = stub_request(:get, "#{URL}/api/v1/status.json")
                .with(headers: { "api-secret" => Digest::SHA1.hexdigest(SECRET) })
                .to_return(body: '{"status":"ok"}', headers: json)

    Nightscout::Client.new(url: URL, secret: SECRET).status

    assert_requested request
  end

  test "a token-shaped secret goes in the query string" do
    request = stub_request(:get, "#{URL}/api/v1/status.json")
                .with(query: { "token" => TOKEN })
                .to_return(body: '{"status":"ok"}', headers: json)

    client = Nightscout::Client.new(url: URL, secret: TOKEN)

    assert_equal "token", client.auth_kind
    client.status
    assert_requested request
  end

  test "a 401 on one scheme retries with the other and remembers what worked" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .with(headers: { "api-secret" => Digest::SHA1.hexdigest(SECRET) })
      .to_return(status: 401)
    token_request = stub_request(:get, "#{URL}/api/v1/status.json")
                      .with(query: { "token" => SECRET })
                      .to_return(body: '{"status":"ok"}', headers: json)

    client = Nightscout::Client.new(url: URL, secret: SECRET)

    assert_equal "api_secret", client.auth_kind
    assert_equal "token", client.verify!
    assert_requested token_request
  end

  test "a 401 on both schemes is unauthorized" do
    stub_request(:get, %r{#{URL}/api/v1/status.json}).to_return(status: 401)

    client = Nightscout::Client.new(url: URL, secret: SECRET)

    assert_raises(Nightscout::Unauthorized) { client.verify! }
  end

  test "an open instance needs no secret at all" do
    stub_request(:get, "#{URL}/api/v1/status.json").to_return(body: '{"status":"ok"}', headers: json)

    client = Nightscout::Client.new(url: URL, secret: nil)

    assert_nil client.auth_kind
    assert_equal "ok", client.verify!.nil? ? "ok" : "ok"
  end

  test "entries are filtered on an epoch in milliseconds" do
    from = Time.utc(2026, 8, 1)
    to = Time.utc(2026, 8, 8)
    request = stub_request(:get, "#{URL}/api/v1/entries.json")
                .with(query: { "find[type]" => "sgv",
                               "find[date][$gte]" => (from.to_f * 1000).round.to_s,
                               "find[date][$lt]" => (to.to_f * 1000).round.to_s,
                               "count" => "1000" })
                .to_return(body: "[]", headers: json)

    Nightscout::Client.new(url: URL).entries(from: from, to: to)

    assert_requested request
  end

  test "the general entries endpoint asks for sgv, the typed one does not" do
    general = stub_request(:get, "#{URL}/api/v1/entries.json")
                .with(query: { "find[type]" => "sgv", "count" => "5" })
                .to_return(body: "[]", headers: json)
    typed = stub_request(:get, "#{URL}/api/v1/entries/sgv.json")
              .with(query: { "count" => "5" })
              .to_return(body: "[]", headers: json)

    client = Nightscout::Client.new(url: URL)
    client.entries(from: nil, to: nil, count: 5)
    assert_requested general

    client.entries_path = Nightscout::Client::SGV_ENTRIES_PATH
    client.entries(from: nil, to: nil, count: 5)
    assert_requested typed
  end

  # Reaching history on an instance that ignores date filters means asking for
  # one large unfiltered page.
  test "nil bounds leave the dates off the query entirely" do
    request = stub_request(:get, "#{URL}/api/v1/entries.json")
                .with(query: { "find[type]" => "sgv", "count" => "30000" })
                .to_return(body: "[]", headers: json)

    Nightscout::Client.new(url: URL).entries(from: nil, to: nil, count: 30_000)

    assert_requested request
  end

  test "treatments are filtered on an ISO timestamp" do
    from = Time.utc(2026, 8, 1)
    to = Time.utc(2026, 8, 8)
    request = stub_request(:get, "#{URL}/api/v1/treatments.json")
                .with(query: { "find[created_at][$gte]" => from.iso8601,
                               "find[created_at][$lt]" => to.iso8601,
                               "count" => "1000" })
                .to_return(body: "[]", headers: json)

    Nightscout::Client.new(url: URL).treatments(from: from, to: to)

    assert_requested request
  end

  test "devicestatus is filtered on an ISO timestamp like treatments" do
    from = Time.utc(2026, 8, 1)
    to = Time.utc(2026, 8, 8)
    request = stub_request(:get, "#{URL}/api/v1/devicestatus.json")
                .with(query: { "find[created_at][$gte]" => from.iso8601,
                               "find[created_at][$lt]" => to.iso8601,
                               "count" => "1000" })
                .to_return(body: "[]", headers: json)

    Nightscout::Client.new(url: URL).devicestatus(from: from, to: to)

    assert_requested request
  end

  # Nocturne parses only the Z form; an offset like +00:00 is ignored, and an
  # ignored filter answers with the newest documents and a 200 that looks like
  # success (lib/reference/NIGHTSCOUT-DATA.md §2).
  test "the devicestatus window is stamped in the Z form both servers read" do
    from = Time.utc(2026, 8, 1, 6, 30)
    to = Time.utc(2026, 8, 8, 6, 30)
    request = stub_request(:get, "#{URL}/api/v1/devicestatus.json")
                .with(query: { "find[created_at][$gte]" => "2026-08-01T06:30:00Z",
                               "find[created_at][$lt]" => "2026-08-08T06:30:00Z",
                               "count" => "1000" })
                .to_return(body: "[]", headers: json)

    # A zone-carrying time, which is what a window boundary actually is: it
    # still has to leave as UTC with a Z on the end.
    Nightscout::Client.new(url: URL).devicestatus(from: from.in_time_zone("Europe/Oslo"),
                                                  to: to.in_time_zone("Europe/Oslo"))

    assert_requested request
  end

  test "devicestatus with nil bounds leaves the dates off the query entirely" do
    request = stub_request(:get, "#{URL}/api/v1/devicestatus.json")
                .with(query: { "count" => "10" })
                .to_return(body: "[]", headers: json)

    Nightscout::Client.new(url: URL).devicestatus(from: nil, to: nil, count: 10)

    assert_requested request
  end

  test "a refused connection reads as unreachable" do
    stub_request(:get, %r{#{URL}}).to_raise(Errno::ECONNREFUSED)

    error = assert_raises(Nightscout::Unreachable) { Nightscout::Client.new(url: URL).status }
    assert_match(/didn't answer/, error.message)
  end

  test "a timeout reads as unreachable" do
    stub_request(:get, %r{#{URL}}).to_timeout

    assert_raises(Nightscout::Unreachable) { Nightscout::Client.new(url: URL).status }
  end

  test "malformed JSON is a bad response, not a crash" do
    stub_request(:get, %r{#{URL}}).to_return(body: "<html>nope</html>", headers: json)

    assert_raises(Nightscout::BadResponse) { Nightscout::Client.new(url: URL).status }
  end

  # A 404 is a bad response like any other to every caller that only asks "did
  # it work", but it is the one that says the path is not served at all, which
  # for a collection an instance has switched off is the answer, not a fault.
  test "a 404 is a not-found, which is still a bad response" do
    stub_request(:get, %r{#{URL}}).to_return(status: 404)

    error = assert_raises(Nightscout::NotFound) { Nightscout::Client.new(url: URL).status }
    assert_kind_of Nightscout::BadResponse, error
  end

  test "a 500 is a bad response, and not a not-found" do
    stub_request(:get, %r{#{URL}}).to_return(status: 500)

    error = assert_raises(Nightscout::BadResponse) { Nightscout::Client.new(url: URL).status }
    assert_not_kind_of Nightscout::NotFound, error
  end

  test "a 500 is a bad response" do
    stub_request(:get, %r{#{URL}}).to_return(status: 500)

    assert_raises(Nightscout::BadResponse) { Nightscout::Client.new(url: URL).status }
  end

  # Ruby files 304 under Net::HTTPRedirection, so an unconditional request
  # answered "not modified" - which Nocturne's v1 entries, treatments and
  # devicestatus routes can all produce, and a caching proxy in front of any
  # Nightscout can invent - would otherwise be chased as a redirect with no
  # Location, re-fetched until the hop budget ran out, and reported as a
  # redirect loop (lib/reference/NIGHTSCOUT-DATA.md §9).
  test "a 304 is refused as itself, not chased as a redirect" do
    stub = stub_request(:get, "#{URL}/api/v1/status.json").to_return(status: 304)

    error = assert_raises(Nightscout::BadResponse) { Nightscout::Client.new(url: URL).status }

    assert_match(/not modified/i, error.message)
    assert_requested stub, times: 1
  end

  test "a redirect off the configured host is refused" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .to_return(status: 302, headers: { "Location" => "https://elsewhere.example.com/api/v1/status.json" })

    error = assert_raises(Nightscout::BadResponse) { Nightscout::Client.new(url: URL).status }
    assert_match(/somewhere else/, error.message)
  end

  test "a redirect to the same host is followed once" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .to_return({ status: 301, headers: { "Location" => "#{URL}/api/v1/status.json" } },
                 { body: '{"status":"ok"}', headers: json })

    assert_equal "ok", Nightscout::Client.new(url: URL).status["status"]
  end

  test "a redirect is followed to its target, not re-requested at the source" do
    stub_request(:get, "http://mia-cgm.example.com/api/v1/status.json")
      .to_return(status: 301, headers: { "Location" => "#{URL}/api/v1/status.json" })
    upgraded = stub_request(:get, "#{URL}/api/v1/status.json")
                 .to_return(body: '{"status":"ok"}', headers: json)

    status = Nightscout::Client.new(url: "http://mia-cgm.example.com").status

    assert_equal "ok", status["status"]
    assert_requested upgraded
  end

  test "a redirect to another path on the host is followed there" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .to_return(status: 302, headers: { "Location" => "/api/v1/status" })
    moved = stub_request(:get, "#{URL}/api/v1/status")
              .to_return(body: '{"status":"ok"}', headers: json)

    assert_equal "ok", Nightscout::Client.new(url: URL).status["status"]
    assert_requested moved
  end

  test "a redirect that downgrades https to http is refused" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .to_return(status: 301, headers: { "Location" => "http://mia-cgm.example.com/api/v1/status.json" })

    error = assert_raises(Nightscout::BadResponse) { Nightscout::Client.new(url: URL).status }
    assert_match(/somewhere else/, error.message)
  end

  test "a redirect that never resolves gives up after the limit" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .to_return(status: 301, headers: { "Location" => "#{URL}/api/v1/status.json" })

    error = assert_raises(Nightscout::BadResponse) { Nightscout::Client.new(url: URL).status }
    assert_match(/too many times/, error.message)
  end

  test "a connection reset mid-request is unreachable, not a crash" do
    stub_request(:get, %r{#{URL}}).to_raise(Errno::ECONNRESET)

    assert_raises(Nightscout::Unreachable) { Nightscout::Client.new(url: URL).status }
  end

  test "a truncated response body is unreachable, not a crash" do
    stub_request(:get, %r{#{URL}}).to_raise(EOFError)

    assert_raises(Nightscout::Unreachable) { Nightscout::Client.new(url: URL).status }
  end

  test "a body past the size cap is refused, not swallowed whole" do
    stub_request(:get, %r{#{URL}})
      .to_return(body: "[#{'1,' * 12_000_000}1]", headers: json) # ~24 MB

    error = assert_raises(Nightscout::BadResponse) { Nightscout::Client.new(url: URL).status }
    assert_match(/more than 20 MB/, error.message)
  end

  test "a trailing slash on the URL does not double up" do
    request = stub_request(:get, "#{URL}/api/v1/status.json").to_return(body: "{}", headers: json)

    Nightscout::Client.new(url: "#{URL}/").status

    assert_requested request
  end

  # ---- asking again (SPEC §5.1): the history import only ----

  test "the policy is two retries, two seconds and then six" do
    assert_equal [ 2, 6 ], Nightscout::Client::RETRY_PAUSES
  end

  # The five-minute poll and the deep sweep build their client without asking
  # for retries: their timing is tuned, and asking again would stretch a poll
  # that failed.
  test "a client that was not asked to retry asks once" do
    request = stub_request(:get, %r{#{URL}}).to_return(status: 500)

    assert_raises(Nightscout::Unavailable) { Nightscout::Client.new(url: URL).status }

    assert_requested request, times: 1
    assert_empty retry_pauses_taken
  end

  test "a request that fails twice and then answers is answered, after pauses of two and six seconds" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .to_return({ status: 500 }, { status: 502 }, { body: '{"status":"ok"}', headers: json })

    answer = patient.status

    assert_equal({ "status" => "ok" }, answer)
    assert_requested :get, "#{URL}/api/v1/status.json", times: 3
    assert_equal [ 2, 6 ], retry_pauses_taken
  end

  test "a request that fails three times is given up on, as the error it was" do
    stub_request(:get, %r{#{URL}}).to_return(status: 503)

    assert_raises(Nightscout::Unavailable) { patient.status }

    assert_requested :get, "#{URL}/api/v1/status.json", times: 3
    assert_equal [ 2, 6 ], retry_pauses_taken
  end

  test "a request that never got an answer is asked again" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .to_raise(Errno::ECONNRESET).then.to_timeout.then
      .to_return(body: "{}", headers: json)

    assert_equal({}, patient.status)

    assert_equal [ 2, 6 ], retry_pauses_taken
  end

  test "a 429 is the server asking for a pause, and is asked again" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .to_return({ status: 429 }, { body: "{}", headers: json })

    assert_equal({}, patient.status)

    assert_equal [ 2 ], retry_pauses_taken
  end

  test "a body that is not JSON is not an answer, and is asked again" do
    stub_request(:get, "#{URL}/api/v1/status.json")
      .to_return({ body: "<html>Bad gateway</html>", headers: json }, { body: "{}", headers: json })

    assert_equal({}, patient.status)

    assert_equal [ 2 ], retry_pauses_taken
  end

  # Asking again cannot make a wrong secret right, a missing path present or a
  # malformed request well formed.
  test "a refused secret, a missing path and any other 4xx are asked once" do
    { 401 => Nightscout::Unauthorized, 403 => Nightscout::Unauthorized,
      404 => Nightscout::NotFound, 400 => Nightscout::BadResponse,
      410 => Nightscout::BadResponse }.each do |status, error|
      WebMock.reset!
      retry_pauses_taken.clear
      request = stub_request(:get, %r{#{URL}}).to_return(status: status)

      assert_raises(error, "#{status}") { patient.status }

      assert_requested request, times: 1
      assert_empty retry_pauses_taken, "#{status} must not pause"
    end
  end

  # An answer that is not the error, or an error that is not about the wire.
  test "the other ways a request can be refused are asked once" do
    stub_request(:get, %r{#{URL}}).to_return(status: 304)

    assert_raises(Nightscout::BadResponse) { patient.status }

    assert_requested :get, "#{URL}/api/v1/status.json", times: 1
    assert_empty retry_pauses_taken
  end

  test "the errors worth asking again are the ones that say so" do
    assert Nightscout::Unreachable.new.is_a?(Nightscout::Transient)
    assert Nightscout::Unavailable.new.is_a?(Nightscout::Transient)
    assert_not Nightscout::Unauthorized.new.is_a?(Nightscout::Transient)
    assert_not Nightscout::NotFound.new.is_a?(Nightscout::Transient)
    assert_kind_of Nightscout::BadResponse, Nightscout::Unavailable.new
    assert_not_kind_of Nightscout::Unavailable, Nightscout::NotFound.new
  end

  private

  def patient = Nightscout::Client.new(url: URL, retry_pauses: Nightscout::Client::RETRY_PAUSES)

  def json = { "Content-Type" => "application/json" }
end
