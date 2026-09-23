require "test_helper"

# How fresh the source's numbers are, on screen: a ring round the avatar, a
# sentence for anyone who cannot see a colour, and a chip in the profile
# (SPEC §7.2).
#
# The mode is set explicitly here. `source_mode` defaults to sidecar in the
# schema, so these tests used to assert the loop's wording and the loop's
# minutes against a Sidecar user — which is the bug they were meant to guard.
class LoopLightTest < ActionDispatch::IntegrationTest
  # The 24-hour clock these were written for (SPEC §4.9).
  setup do
    @user = create_user_with_passkey(timezone: "UTC", source_mode: "default", aid_app: "trio", clock: "24h")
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

  test "a 12-hour account reads the red time on the 12-hour clock" do
    @user.update!(clock: "12h")
    reading_at 25.minutes.ago

    get diary_path

    assert_select ".avatar-button[aria-label=?]", "Loop hasn't run since 2:05 pm"
    assert_select ".status-line", text: /Trio hasn't sent any readings to Diaberry since 2:05 pm\./

    get profile_path

    assert_select ".chip--loop[data-loop=red]", text: "Loop hasn't run since 2:05 pm"
  end

  test "a light quiet since yesterday names the day everywhere it says the time" do
    reading_at 1.day.ago

    get diary_path

    assert_select ".avatar-button[aria-label=?]", "Loop hasn't run since 20 Aug, 14:30"
    assert_select ".status-line", text: /Trio hasn't sent any readings to Diaberry since 20 Aug, 14:30\./

    get profile_path

    assert_select ".chip--loop[data-loop=red]", text: "Loop hasn't run since 20 Aug, 14:30"
  end

  test "the red line renders above the card" do
    reading_at 25.minutes.ago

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

  # ---- Sidecar (SPEC §7.2) ------------------------------------------------
  #
  # Nothing arrives between polls, so the thresholds follow the cadence that
  # actually delivers. At five minutes that cadence is nearly the loop's own,
  # and the light behaves the way Default's does — with room for one source
  # cycle and one poll cycle before it worries.

  test "a Sidecar install checked a poll ago is green" do
    @user.update!(source_mode: "sidecar")
    reading_at 12.minutes.ago

    get diary_path

    assert_select ".avatar-button[data-loop=green]"
    assert_select ".avatar-button[aria-label=?]",
                  "Newest reading from Nightscout 12 minutes ago · Diaberry checks every 5 minutes."
    # The line above the card is for a source that has stopped, and this one
    # has not.
    assert_select ".status-line", count: 0
  end

  test "Sidecar turns amber on a missed poll and red on two" do
    @user.update!(source_mode: "sidecar")
    reading_at 16.minutes.ago

    get diary_path
    assert_select ".avatar-button[data-loop=amber]"

    travel 10.minutes
    get diary_path
    assert_select ".avatar-button[data-loop=red]"
    assert_select ".avatar-button[aria-label=?]",
                  "No readings from Nightscout since 14:14 · Diaberry checks every 5 minutes"
  end

  # There is no loop in Sidecar. Naming one was naming a thing that does not
  # exist in this mode.
  test "Sidecar never says Loop" do
    @user.update!(source_mode: "sidecar")

    [ 2.hours, 8.hours, 20.hours ].each do |age|
      GlucoseReading.delete_all
      reading_at age.ago

      get diary_path
      label = css_select(".avatar-button").first["aria-label"]
      assert_no_match(/Loop/, label, "#{age.inspect} old still said Loop")

      get profile_path
      assert_no_match(/Loop/, css_select(".chip--loop").first.text)
    end
  end

  test "the Sidecar chip is the short form, and carries no cadence" do
    @user.update!(source_mode: "sidecar")
    reading_at 3.minutes.ago

    get profile_path

    # The cadence belongs in the tooltip, which has room for it; the chip sits
    # beside the tabs and does not.
    assert_select ".chip--loop[data-loop=green]", text: "Newest reading 3 min ago"
  end

  private

  def reading_at(at)
    GlucoseReading.import([ { measured_at: at, value_mgdl: 120, day: at.to_date,
                              source_uid: "r-#{at.to_i}" } ])
    DayStat.recompute(at.to_date, user: @user)
  end
end
