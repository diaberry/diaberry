require "test_helper"

# The saved screens the tour plays on, and the policy they are served under
# (SPEC §6.2, §8.13).
class TourStageTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC", setup_finished_at: Time.utc(2026, 8, 21, 9))
    Current.user = @user
    sign_in_with_passkey
  end

  test "it needs a signed-in person" do
    stranger = open_session
    stranger.get tour_screen_path("diary")

    assert_equal new_session_url, stranger.response.location
  end

  test "a screen the tour does not have is not found" do
    get "/tour/screens/nowhere"

    assert_response :not_found
  end

  test "a screen is the saved copy for the units and clock the person reads in" do
    {
      [ "mmol", "24h" ] => "mmol_24h", [ "mmol", "12h" ] => "mmol_12h",
      [ "mgdl", "24h" ] => "mgdl_24h", [ "mgdl", "12h" ] => "mgdl_12h"
    }.each do |(units, clock), set|
      @user.update!(units: units, clock: clock)
      get tour_screen_path("diary")

      assert_response :success
      assert_equal Tour::Screens.file(set, "diary").read.strip, shell_of(response.body).strip,
                   "#{units} #{clock} should be given #{set}"
    end
  end

  test "the page is a bare stage: the saved screen under the app's styles and scripts, with Turbo off" do
    get tour_screen_path("diary")

    assert_select "body.tour-stage[data-turbo=false] div.shell", 1
    assert_select "link[rel=stylesheet]", 2
    assert_select "script[type=importmap]", 1
    # None of what the app wraps round a page of its own.
    assert_select "#tour", count: 0
    assert_select ".install-banner", count: 0
    assert_select ".tz-card", count: 0
    assert_select "[data-controller~=live-refresh]", count: 0
    assert_select "meta[name=turbo-visit-control][content=reload]", 1
  end

  test "it is the one page that may be framed, and the one that may do the least" do
    get tour_screen_path("diary")
    policy = response.headers["Content-Security-Policy"]

    assert_includes policy, "frame-ancestors 'self'"
    assert_includes policy, "form-action 'none'"
    assert_includes policy, "connect-src 'none'"
    assert_includes policy, "default-src 'none'"
    assert_includes policy, "script-src 'self'"
    assert_no_match(/unsafe-inline|unsafe-eval/, policy)
  end

  test "the rest of the app gained a permission to frame its own stage and nothing else" do
    get diary_path
    directives = directives_of(response.headers["Content-Security-Policy"])

    assert_equal [ "'self'" ], directives["frame-src"]
    assert_equal [ "'none'" ], directives["frame-ancestors"], "no page but the stage may be framed"
    assert_equal [ "'self'" ], directives["form-action"]
    assert_equal [ "'self'" ], directives["connect-src"]
    assert_equal %w[base-uri connect-src default-src font-src form-action frame-ancestors frame-src
                    img-src manifest-src object-src script-src style-src worker-src],
                 directives.keys.sort
  end

  test "every screen the tour names has a copy in every set" do
    Tour::Screens::SETS.product(Tour::Screens::NAMES).each do |set, name|
      assert Tour::Screens.file(set, name).exist?, "#{set}/#{name} is missing"
    end
  end

  private

  def shell_of(body) = Nokogiri::HTML5(body).at_css("div.shell").to_html

  def directives_of(policy)
    policy.split(";").map { it.strip.split(" ") }.to_h { |name, *values| [ name, values.map { |v| v.start_with?("'nonce-") ? "nonce" : v } - [ "nonce" ] ] }
  end
end
