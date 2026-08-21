require "test_helper"

class Nightscout::ProbeTest < ActiveSupport::TestCase
  URL = "https://mia-cgm.example.com".freeze

  test "a working instance with data comes back ok" do
    stub_request(:get, %r{#{URL}/api/v1/status.json}).to_return(body: '{"status":"ok"}', headers: json)
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(
      body: [ { "store" => { "D" => { "timezone" => "Europe/Oslo" } } } ].to_json, headers: json
    )
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json}).to_return(
      body: [ { "_id" => "a", "date" => 1_755_000_000_000, "sgv" => 120 } ].to_json, headers: json
    )

    result = Nightscout::Probe.run(url: URL, secret: "secret")

    assert result.ok?
    assert_equal "ok", result.status
    assert_equal "api_secret", result.auth_kind
    assert_equal "Europe/Oslo", result.timezone
    assert_not result.empty_source?
  end

  test "an instance with no readings ever is flagged as an empty source" do
    stub_request(:get, %r{#{URL}/api/v1/status.json}).to_return(body: "{}", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json}).to_return(body: "[]", headers: json)

    result = Nightscout::Probe.run(url: URL, secret: nil)

    assert result.ok?
    assert result.empty_source?
  end

  test "a wrong secret says so in plain words" do
    stub_request(:get, %r{#{URL}/api/v1/status.json}).to_return(status: 401)

    result = Nightscout::Probe.run(url: URL, secret: "wrong")

    assert_not result.ok?
    assert_equal "unauthorized", result.status
    assert_match(/secret is wrong/, result.error)
  end

  test "an address that does not answer says so in plain words" do
    stub_request(:get, %r{#{URL}/api/v1/status.json}).to_timeout

    result = Nightscout::Probe.run(url: URL, secret: "secret")

    assert_not result.ok?
    assert_equal "unreachable", result.status
    assert_match(/didn't answer/, result.error)
  end

  test "an instance that answers with something other than JSON is unreachable, not a crash" do
    stub_request(:get, %r{#{URL}/api/v1/status.json}).to_return(body: "<html>", headers: json)

    result = Nightscout::Probe.run(url: URL, secret: "secret")

    assert_not result.ok?
    assert_equal "unreachable", result.status
  end

  private

  def json = { "Content-Type" => "application/json" }
end
