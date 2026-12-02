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

  # ---- the one line it writes -------------------------------------------
  # A refusal that left nothing behind would leave a person whose app cannot
  # upload with no way to find out why.

  test "a refusal writes one line: the size and the address, and never the path" do
    log = capture_log do
      call("/b/kq7fw2d3m2pabcde/api/v1/entries", length: 3 * 1024 * 1024,
           env: { "REMOTE_ADDR" => "203.0.113.5" })
    end

    assert_equal 1, log.lines.size, log
    assert_includes log, "3.0 MB"
    assert_includes log, "203.0.113.5"
    assert_not_includes log, "kq7fw2d3m2pabcde", "the path carries a share token, and nothing has moved it out yet"
  end

  test "text from a header cannot put its own words in the log" do
    log = capture_log do
      call("/api/v1/entries.json", length: MAX + 1,
           env: { "REMOTE_ADDR" => "127.0.0.1", "HTTP_X_FORWARDED_FOR" => "198.51.100.1\nfake log line" })
    end

    assert_equal 1, log.lines.size, log
    assert_not_includes log, "fake log line"
  end

  test "an address that is not one is written as unknown, not as it came" do
    log = capture_log { call("/api/v1/entries.json", length: MAX + 1, env: { "REMOTE_ADDR" => "not an address" }) }

    assert_includes log, "unknown"
    assert_not_includes log, "not an address"
  end

  test "a body that goes through writes nothing" do
    assert_empty capture_log { call("/api/v1/entries.json", length: MAX) }
  end

  private

  # Returns the status, whether the app behind was called, and the response.
  # The length is declared, not sent: the middleware answers from the header,
  # which is the point of it.
  def call(path, length:, env: {})
    reached = false
    app = ->(_env) { reached = true; [ 200, {}, [ "ok" ] ] }
    env = env.merge("CONTENT_LENGTH" => length.to_s) if length

    response = Rack::MockRequest.new(Beacon::BodyLimit.new(app)).post(path, env)

    [ response.status, reached, response.headers, response.body ]
  end

  def capture_log
    log = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(log)
    yield
    log.string
  ensure
    Rails.logger = original
  end
end
