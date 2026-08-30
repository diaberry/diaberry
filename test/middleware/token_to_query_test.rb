require "test_helper"

# A share token is a password that lives in the path, and Rails filters query
# parameters rather than path segments. This moves it before anything logs it
# (SPEC §6.6).
class Beacon::TokenToQueryTest < ActiveSupport::TestCase
  TOKEN = "kq7fw2d3m2pabcde".freeze

  test "/b/<t>/api/v1/entries.json becomes /b/_/api/v1/entries.json?share_token=<t>" do
    env = call("/b/#{TOKEN}/api/v1/entries.json")

    assert_equal "/b/_/api/v1/entries.json", env["PATH_INFO"]
    assert_equal "share_token=#{TOKEN}", env["QUERY_STRING"]
  end

  test "a bare /b/<t> is rewritten too" do
    env = call("/b/#{TOKEN}")

    assert_equal "/b/_", env["PATH_INFO"]
    assert_equal "share_token=#{TOKEN}", env["QUERY_STRING"]
  end

  test "/i/<t> becomes /i/_?link_token=<t>" do
    %w[i d s].each do |letter|
      env = call("/#{letter}/#{TOKEN}")

      assert_equal "/#{letter}/_", env["PATH_INFO"]
      assert_equal "link_token=#{TOKEN}", env["QUERY_STRING"]
    end
  end

  test "a trailing slash on a link is tolerated" do
    env = call("/i/#{TOKEN}/")

    assert_equal "/i/_", env["PATH_INFO"]
    assert_equal "link_token=#{TOKEN}", env["QUERY_STRING"]
  end

  test "an existing query string is kept" do
    env = call("/b/#{TOKEN}/api/v1/entries.json", query: "count=10&find%5Btype%5D=sgv")

    assert_equal "count=10&find%5Btype%5D=sgv&share_token=#{TOKEN}", env["QUERY_STRING"]
  end

  # Our own output must never be rewritten again: a second `share_token=_` would
  # be appended, and the last one wins - so the middleware would throw away the
  # real token on the way back from a redirect.
  test "an already-rewritten path is left alone" do
    env = call("/i/_", query: "link_token=#{TOKEN}")

    assert_equal "/i/_", env["PATH_INFO"]
    assert_equal "link_token=#{TOKEN}", env["QUERY_STRING"]

    env = call("/b/_/api/v1/entries.json", query: "share_token=#{TOKEN}")

    assert_equal "/b/_/api/v1/entries.json", env["PATH_INFO"]
    assert_equal "share_token=#{TOKEN}", env["QUERY_STRING"]
  end

  # Nightscout's v2 handshake carries the credential in the last path segment
  # too, and on the write door that credential is the upload password (§5.13).
  test "the token in an /api/v2/authorization/request path is moved as well" do
    env = call("/api/v2/authorization/request/#{TOKEN}")

    assert_equal "/api/v2/authorization/request/_", env["PATH_INFO"]
    assert_equal "auth_token=#{TOKEN}", env["QUERY_STRING"]
  end

  test "under /b both tokens are moved, and neither is left in the path" do
    env = call("/b/#{TOKEN}/api/v2/authorization/request/#{TOKEN}")

    assert_equal "/b/_/api/v2/authorization/request/_", env["PATH_INFO"]
    assert_equal "auth_token=#{TOKEN}&share_token=#{TOKEN}", env["QUERY_STRING"]
  end

  test "a .json suffix stays on the path and off the token" do
    env = call("/api/v2/authorization/request/#{TOKEN}.json")

    assert_equal "/api/v2/authorization/request/_.json", env["PATH_INFO"]
    assert_equal "auth_token=#{TOKEN}", env["QUERY_STRING"]
  end

  test "an already-rewritten handshake path is left alone" do
    env = call("/api/v2/authorization/request/_", query: "auth_token=#{TOKEN}")

    assert_equal "/api/v2/authorization/request/_", env["PATH_INFO"]
    assert_equal "auth_token=#{TOKEN}", env["QUERY_STRING"]
  end

  test "other paths pass through untouched" do
    [ "/diary", "/api/v1/entries.json", "/b", "/b/", "/profile", "/i", "/setup/abc",
      "/api/v2/authorization/request", "/api/v3/entries" ].each do |path|
      env = call(path, query: "keep=me")

      assert_equal path, env["PATH_INFO"], "#{path} is not a token path"
      assert_equal "keep=me", env["QUERY_STRING"]
    end
  end

  test "a link path with something after the token is left alone" do
    # /d/<token>/anything is not a shape we mint, so it is not ours to rewrite.
    env = call("/d/#{TOKEN}/extra")

    assert_equal "/d/#{TOKEN}/extra", env["PATH_INFO"]
  end

  test "the original request line is left as the server wrote it" do
    original = "/b/#{TOKEN}/api/v1/entries.json"
    env = call(original, extras: { "REQUEST_URI" => original, "ORIGINAL_FULLPATH" => original })

    # Rails logs `filtered_path`, built from PATH_INFO and the filtered query,
    # so nothing reads these - and rewriting them would hide the real request
    # from anyone debugging with a proxy in front.
    assert_equal original, env["REQUEST_URI"]
    assert_equal original, env["ORIGINAL_FULLPATH"]
  end

  private

  def call(path, query: "", extras: {})
    seen = nil
    app = ->(env) { seen = env.dup; [ 200, {}, [ "ok" ] ] }
    middleware = Beacon::TokenToQuery.new(app)

    Rack::MockRequest.new(middleware)
                     .get("#{path}#{"?#{query}" unless query.empty?}", extras)
    seen
  end
end
