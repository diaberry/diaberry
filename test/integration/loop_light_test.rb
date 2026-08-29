require "test_helper"

# How fresh the loop's numbers are, on screen: a ring round the avatar, a
# sentence for anyone who cannot see a colour, and a chip in the profile
# (SPEC §7.2).
class LoopLightTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 21, 14, 30)
  end

  teardown { travel_back }

  test "the avatar carries the ring and the sentence" do
    reading_at 3.minutes.ago

    get diary_path

    assert_select ".avatar-button[data-loop=green]"
    assert_select ".avatar-button[aria-label=?]", "Loop ran 3 minutes ago."

    travel 4.minutes
    get diary_path

    assert_select ".avatar-button[data-loop=amber]"
    assert_select ".avatar-button[aria-label=?]", "Loop last ran 7 minutes ago."

    travel 30.minutes
    get diary_path

    assert_select ".avatar-button[data-loop=red]"
    assert_select ".avatar-button[aria-label=?]", "Loop hasn't run since 14:27"
  end

  test "no data draws no ring and no chip" do
    get diary_path

    assert_select ".avatar-button[data-loop]", count: 0
    assert_select ".avatar-button[aria-label]", count: 0

    get profile_path

    assert_select ".chip--loop", count: 0
  end

  test "the profile chip reads the same sentence, short form" do
    reading_at 3.minutes.ago

    get profile_path

    assert_select ".chip--loop[data-loop=green]", text: "Loop ran 3 min ago"

    travel 12.minutes
    get profile_path

    assert_select ".chip--loop[data-loop=red]", text: "Loop hasn't run since 14:27"
  end

  test "the diary etag moves when the light changes" do
    reading_at 3.minutes.ago

    get diary_path
    etag = response.headers["ETag"]
    assert etag.present?

    get diary_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :not_modified

    travel 5.minutes
    get diary_path, headers: { "HTTP_IF_NONE_MATCH" => etag }

    assert_response :success
    assert_select ".avatar-button[data-loop=amber]"
  end

  test "the red line renders above the card" do
    reading_at 25.minutes.ago
    @user.update!(source_mode: "default", aid_app: "trio")

    get diary_path

    assert_select ".status-line", text: /Trio hasn't sent any readings to Diaberry since 14:05\./
    assert_select ".status-line__cta", text: "Check the connection"
    # The PORO builds the path itself, so the diary's window params do not ride
    # along into a page that ignores them.
    assert_select ".status-line__cta[href=?]", "/profile?manage=1"

    get profile_path

    assert_select ".status-line", text: /hasn't sent any readings/
    assert_select ".status-line__cta", count: 0
  end

  test "a green loop above range draws no line at all" do
    reading_at 2.minutes.ago

    get diary_path

    assert_select ".status-line", count: 0
  end

  private

  def reading_at(at)
    GlucoseReading.import([ { measured_at: at, value_mgdl: 120, day: at.to_date,
                              source_uid: "r-#{at.to_i}" } ])
    DayStat.recompute(at.to_date, user: @user)
  end
end
