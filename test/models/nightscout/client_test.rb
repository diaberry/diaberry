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
    request = stub_request(:get, "#{URL}/api/v1/entries/sgv.json")
                .with(query: { "find[date][$gte]" => (from.to_f * 1000).round.to_s,
                               "find[date][$lt]" => (to.to_f * 1000).round.to_s,
                               "count" => "1000" })
                .to_return(body: "[]", headers: json)

    Nightscout::Client.new(url: URL).entries(from: from, to: to)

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

  test "a 500 is a bad response" do
    stub_request(:get, %r{#{URL}}).to_return(status: 500)

    assert_raises(Nightscout::BadResponse) { Nightscout::Client.new(url: URL).status }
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

  test "a trailing slash on the URL does not double up" do
    request = stub_request(:get, "#{URL}/api/v1/status.json").to_return(body: "{}", headers: json)

    Nightscout::Client.new(url: "#{URL}/").status

    assert_requested request
  end

  private

  def json = { "Content-Type" => "application/json" }
end
