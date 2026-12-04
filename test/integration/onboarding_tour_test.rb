require "test_helper"

# The onboarding tour's popup, and the one thing it saves (SPEC §8.13).
class OnboardingTourTest < ActionDispatch::IntegrationTest
  IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 " \
           "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

  setup do
    @user = create_user_with_passkey(timezone: "UTC", setup_finished_at: Time.utc(2026, 8, 21, 9))
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  def screens = [ diary_path, patterns_path, day_path("2026-08-20"), profile_path, reports_path ]

  # ---- the popup ----------------------------------------------------------

  test "a newly set up account is offered the tour on every screen, by its first name" do
    screens.each do |path|
      get path

      assert_response :success, path
      assert_select "#tour[data-controller=tour][data-turbo-permanent]", 1, path
      assert_select "#tour .tour-card:not([hidden]) .tour-card__title", text: /Welcome to Diaberry, Mia\./, count: 1
      assert_select "#tour .tour-card__text", text: "Want a quick tour of how everything works?"
    end
  end

  test "the card has the two ways out and nothing else to press" do
    get diary_path

    assert_select "#tour button.tour-card__start", text: "Let’s start"
    assert_select "#tour form[action=?] button", tour_path(note: 1, length: nil, start: nil), text: "I already know how it works"
    assert_select "#tour form input[name=_method][value=patch]"
    assert_select "#tour a", count: 0
  end

  test "it asks first: the install banner and the time zone card wait for it" do
    get diary_path

    assert_select ".tour-card:not([hidden])"
    assert_select ".install-banner", count: 0
    assert_select ".tz-card", count: 0

    patch tour_path
    get diary_path

    assert_select "#tour", count: 0
    assert_select ".install-banner.tz-card", count: 1, text: /Change time zone/
    assert_select ".install-banner:not(.tz-card)", count: 1
  end

  test "nothing about it is drawn for a phone" do
    [ diary_path, profile_path ].each do |path|
      get path, headers: { "User-Agent" => IPHONE }

      assert_response :success
      assert_select "#tour", count: 0
      assert_select ".tour-card", count: 0
      assert_select "[data-tour-restart]", count: 0
    end
  end

  test "a phone looking at the diary does not end it for the computer" do
    get diary_path, headers: { "User-Agent" => IPHONE }

    assert_nil @user.reload.tour_finished_at
    get diary_path
    assert_select ".tour-card:not([hidden])"
  end

  # ---- ending it -----------------------------------------------------------

  test "ending it sets the flag once, and again changes nothing" do
    assert_nil @user.tour_finished_at

    patch tour_path
    first = @user.reload.tour_finished_at
    assert_equal Time.utc(2026, 8, 21, 12), first

    travel 3.hours
    patch tour_path, params: { note: 1 }

    assert_equal first, @user.reload.tour_finished_at, "the first answer stands"
  end

  test "the skip answers a Turbo Stream that puts the container back, hidden, with where the tour lives" do
    patch tour_path(note: 1), as: :turbo_stream

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    # Replaced and not updated, so the stage and whatever the controller was
    # holding go with the element.
    assert_select "turbo-stream[action=replace][target=tour]", 1
    assert_select "turbo-stream template #tour[data-controller=tour]", 1
    assert_select "turbo-stream template .tour-card[data-tour-target=welcome][hidden]", 1
    assert_select "turbo-stream template .tour-note[data-controller=fade-out]",
                  text: /The tour will be waiting in Profile whenever you want it\./
  end

  test "leaving it any other way says nothing" do
    patch tour_path, as: :turbo_stream

    assert_select "turbo-stream template .tour-card[data-tour-target=welcome][hidden]", 1
    assert_select "turbo-stream template .tour-note", count: 0
  end

  test "the closing screen's button ends it and goes to the Diary, from wherever it was started" do
    patch tour_path(to: "diary"), headers: { "HTTP_REFERER" => profile_url }

    assert_redirected_to root_path
    assert_response :see_other
    assert_not_nil @user.reload.tour_finished_at
  end

  test "without Turbo it goes back where it was" do
    patch tour_path, headers: { "HTTP_REFERER" => patterns_url }

    assert_redirected_to patterns_url
    assert_not_nil @user.reload.tour_finished_at
  end

  test "it needs a signed-in person" do
    stranger = open_session
    stranger.patch tour_path

    assert_equal new_session_url, stranger.response.location
    assert_nil @user.reload.tour_finished_at
  end

  test "once it is over the popup is gone from every screen, for good" do
    patch tour_path

    (screens - [ profile_path ]).each do |path|
      get path
      assert_select "#tour", count: 0
    end
  end

  # ---- Profile: the way back ---------------------------------------------

  test "Profile keeps the way back, drawn hidden, whether or not the tour is over" do
    patch tour_path
    get profile_path

    assert_select "#tour .tour-card[data-tour-target=welcome][hidden]", 1
    assert_select ".tour-restart button[data-tour-restart]", text: "Restart the tour"
    assert_select "#about, .stack", text: /About this app/
  end

  test "Profile draws the card itself while the tour is waiting, and the restart too" do
    get profile_path

    assert_select "#tour .tour-card:not([hidden])", 1
    assert_select ".tour-restart button[data-tour-restart]", 1
  end

  test "an account that has not finished setup is shown none of it" do
    @user.update_columns(setup_finished_at: nil)
    get profile_path

    assert_select "#tour", count: 0
    assert_select "[data-tour-restart]", count: 0
  end

  # ---- the etag trap (SPEC §11.6) ------------------------------------------

  # The popup is drawn by the layout, so the three screens that answer 304
  # would hand back the page that still has it. The flag is moved here with
  # `update_columns`, which leaves the user's `updated_at` alone — that key
  # already moves for a real PATCH — so what is being asked is whether the
  # popup is in the etag by itself.
  ETAGGED = %w[/diary /patterns /days/2026-08-20].freeze

  # A phone has signed in, which ends the install banner for good (SPEC §7.5).
  # Otherwise the banner coming back when the popup goes would move the key
  # all by itself, and a tour state missing from it would go unnoticed.
  def with_the_install_banner_out_of_the_way
    Device.open!(user: @user, request: ActionDispatch::Request.new(
      "HTTP_USER_AGENT" => IPHONE, "REMOTE_ADDR" => "127.0.0.1"
    ))
  end

  # Patterns marks what it showed as read on a first visit, which moves its own
  # key once; the second visit is the one whose etag holds still.
  def settled_etag(path)
    get path
    get path
    response.headers["ETag"]
  end

  test "an etag taken with the popup up is not good for the page without it" do
    with_the_install_banner_out_of_the_way
    ETAGGED.each do |path|
      etag = settled_etag(path)
      assert_select ".tour-card:not([hidden])", 1, "#{path} should carry the card"
      get path, headers: { "If-None-Match" => etag }
      assert_response :not_modified, "#{path}: nothing moved, so a 304 is right"

      @user.update_columns(tour_finished_at: Time.current)

      get path, headers: { "If-None-Match" => etag }
      assert_response :success, "#{path} would answer 304 and paint the popup that is gone"
      assert_select "#tour", count: 0
      refute_equal etag, response.headers["ETag"]

      @user.update_columns(tour_finished_at: nil)
    end
  end

  test "an etag taken before the sheet was started does not paint the card that says it can be" do
    with_the_install_banner_out_of_the_way
    @user.update_columns(aid_app: "trio")
    ETAGGED.each do |path|
      etag = settled_etag(path)
      assert_select ".tour-step[data-key=therapy] .tour-card__text", text: /You can start today/, message: path

      Therapy::Sheet.current.update_columns(started_on: Date.new(2026, 8, 1))

      get path, headers: { "If-None-Match" => etag }
      assert_response :success, "#{path} would answer 304 and say the sheet can be started"
      refute_includes css_select(".tour-step[data-key=therapy] .tour-card__text").first.text, "You can start today", path

      Therapy::Sheet.current.update_columns(started_on: nil)
    end
  end

  test "so is the real thing, through the PATCH" do
    get diary_path
    etag = response.headers["ETag"]

    patch tour_path
    get diary_path, headers: { "If-None-Match" => etag }

    assert_response :success
    assert_select "#tour", count: 0
  end
end
