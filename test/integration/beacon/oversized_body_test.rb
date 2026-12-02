require "test_helper"

# The cost of an oversized body is paid before the first before_action runs:
# Rails builds the request's filtered parameters for its log line, which parses
# the whole JSON document, and a controller filter can only refuse afterwards.
# So the refusal has to come from in front of the controllers (SPEC §5.10), and
# this is the test that it does: an oversized body never reaches one at all.
class Beacon::OversizedBodyTest < ActionDispatch::IntegrationTest
  OVERSIZE = Beacon::BodyLimit::MAX_BYTES + 1

  test "an oversized JSON body from a stranger never reaches a controller" do
    reached = []
    watch = ->(*, payload) { reached << payload[:controller] }

    ActiveSupport::Notifications.subscribed(watch, "start_processing.action_controller") do
      post "/api/v1/entries.json", params: { "note" => "x" * OVERSIZE }.to_json,
           headers: { "CONTENT_TYPE" => "application/json" }
    end

    assert_response :content_too_large
    assert_equal({ "status" => 413, "message" => "Payload Too Large" }, JSON.parse(response.body))
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_empty reached, "the body was handed to #{reached.first}, which parses it before it can refuse"
  end

  # Through the whole stack, where the address is the one the controllers see.
  test "the refusal leaves one line saying who and how much" do
    log = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(log)

    post "/api/v1/entries.json", params: "x" * OVERSIZE, env: { "REMOTE_ADDR" => "203.0.113.9" }

    assert_response :content_too_large
    assert_equal 1, log.string.lines.size, log.string
    assert_includes log.string, "203.0.113.9"
  ensure
    Rails.logger = original
  end

  test "the same goes for the read door and a form body" do
    reached = []
    watch = ->(*, payload) { reached << payload[:controller] }

    ActiveSupport::Notifications.subscribed(watch, "start_processing.action_controller") do
      post "/b/kq7fw2d3m2pabcde/api/v1/entries", params: "note=#{'x' * OVERSIZE}"
    end

    assert_response :content_too_large
    assert_empty reached
  end
end
