require "test_helper"

# The doors take no body over two megabytes, and say so before anything has
# read it (SPEC §5.10).
class Beacon::BodyLimitTest < ActiveSupport::TestCase
  MAX = Beacon::BodyLimit::MAX_BYTES

  test "a body at the limit goes through" do
    status, reached = call("/api/v1/entries.json", length: MAX)

    assert_equal 200, status
    assert reached
  end

  test "a body one byte over is a 413 in the door's own words, and the app is never called" do
    status, reached, headers, body = call("/api/v1/entries.json", length: MAX + 1)

    assert_equal 413, status
    assert_not reached
    assert_equal({ "status" => 413, "message" => "Payload Too Large" }, JSON.parse(body))
    assert_equal "application/json; charset=utf-8", headers["content-type"]
    assert_equal "no-store", headers["cache-control"]
    assert_equal "no-referrer", headers["referrer-policy"]
    assert_equal "noindex", headers["x-robots-tag"]
  end

  test "every path a door answers is covered" do
    [ "/api/v1/entries.json", "/api/v3/treatments", "/api/v2/authorization/request/_",
      "/api/anything/at/all", "/b/kq7fw2d3m2pabcde/api/v1/entries", "/b/_/api/v1/entries",
      "/socket.io/", "/socket.io" ].each do |path|
      status, reached = call(path, length: MAX + 1)

      assert_equal 413, status, path
      assert_not reached, path
    end
  end

  test "a page of the app is not a door, and keeps the limits it already has" do
    [ "/", "/profile", "/berry_import", "/i/kq7fw2d3m2pabcde", "/apis", "/bank" ].each do |path|
      status, reached = call(path, length: MAX + 1)

      assert_equal 200, status, path
      assert reached, path
    end
  end

  test "a request that sends no length is not a large one" do
    status, reached = call("/api/v1/entries.json", length: nil)

    assert_equal 200, status
    assert reached
  end

  private

  # Returns the status, whether the app behind was called, and the response.
  # The length is declared, not sent: the middleware answers from the header,
  # which is the point of it.
  def call(path, length:)
    reached = false
    app = ->(_env) { reached = true; [ 200, {}, [ "ok" ] ] }
    env = length ? { "CONTENT_LENGTH" => length.to_s } : {}

    response = Rack::MockRequest.new(Beacon::BodyLimit.new(app)).post(path, env)

    [ response.status, reached, response.headers, response.body ]
  end
end
