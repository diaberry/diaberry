require "test_helper"

# Modelled on a real instance that reports version "0.0.0.0" and behaves in
# three non-standard ways at once: /entries/sgv.json answers with ten documents
# whatever `count` asks for, /entries.json returns the whole collection, and
# every find[date] spelling is ignored.
class Nightscout::CapabilitiesTest < ActiveSupport::TestCase
  URL = "https://mia-cgm.example.com".freeze

  test "a well-behaved instance keeps the general endpoint and its filters" do
    stub_entries_json { |query| inside_window(query) }
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    capabilities = Nightscout::Capabilities.detect(client)

    assert_equal Nightscout::Client::ENTRIES_PATH, capabilities.entries_path
    assert capabilities.entry_dates_filtered?
    assert capabilities.treatment_dates_filtered?
  end

  test "an instance that answers a past window with today's readings is not filtering" do
    stub_entries_json { [ entry(Time.current, "now") ] }
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    capabilities = Nightscout::Capabilities.detect(client)

    assert_not capabilities.entry_dates_filtered?
  end

  test "an empty answer is not evidence that filters are broken" do
    stub_entries_json { [] }
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    # nothing four weeks ago is ordinary for a new sensor
    assert Nightscout::Capabilities.detect(client).entry_dates_filtered?
  end

  test "the typed endpoint is used only when the general one returns nothing" do
    stub_request(:get, %r{#{URL}/api/v1/entries\.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv\.json})
      .to_return(body: [ entry(Time.current, "a") ].to_json, headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    capabilities = Nightscout::Capabilities.detect(client)

    assert_equal Nightscout::Client::SGV_ENTRIES_PATH, capabilities.entries_path
  end

  test "treatments are judged on their own, not on what entries did" do
    stub_entries_json { |query| inside_window(query) }
    stub_request(:get, %r{#{URL}/api/v1/treatments.json})
      .to_return(body: [ { "_id" => "t", "created_at" => Time.current.utc.iso8601,
                           "eventType" => "Meal Bolus", "insulin" => 5 } ].to_json, headers: json)

    capabilities = Nightscout::Capabilities.detect(client)

    assert capabilities.entry_dates_filtered?
    assert_not capabilities.treatment_dates_filtered?
  end

  test "an instance that cannot be reached is assumed well-behaved rather than crashing" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_timeout
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_timeout

    capabilities = Nightscout::Capabilities.detect(client)

    assert capabilities.entry_dates_filtered?
    assert_equal Nightscout::Client::ENTRIES_PATH, capabilities.entries_path
  end

  private

  def client = Nightscout::Client.new(url: URL, secret: "secret", auth_kind: "api_secret")

  def json = { "Content-Type" => "application/json" }

  def stub_entries_json(&block)
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return do |request|
      { body: block.call(CGI.parse(request.uri.query.to_s)).to_json, headers: json }
    end
  end

  # Answers with a document that really does sit inside the asked-for window.
  def inside_window(query)
    gte = query["find[date][$gte]"]&.first
    return [ entry(Time.current, "recent") ] if gte.blank?
    [ entry(Time.at(gte.to_i / 1000.0).utc + 1.hour, "in-window") ]
  end

  def entry(at, id)
    { "_id" => id, "type" => "sgv", "date" => (at.to_f * 1000).round, "sgv" => 120 }
  end
end
