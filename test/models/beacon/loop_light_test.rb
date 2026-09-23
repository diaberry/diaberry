require "test_helper"

# How long ago the source last said anything, in three colours (SPEC §7.2).
#
# These describe Default mode, where the AID uploads as it runs and minutes are
# the unit. The mode is explicit because `source_mode` defaults to sidecar in
# the schema — which is how a loop's ten minutes came to be applied to a
# six-hourly poll in the first place. Sidecar has its own section below.
class Beacon::LoopLightTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 14, 30)

  # On the 24-hour clock these were written for; the 12-hour form of the
  # red sentence is asserted on its own below (SPEC §4.9).
  setup do
    @user = create_user(timezone: "Europe/Oslo", source_mode: "default", aid_app: "trio", clock: "24h")
    Current.user = @user
  end

  test "green under six minutes" do
    reading_at NOW - 5.minutes

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal :green, light.state
    assert_equal 5, light.age_minutes
    assert_not light.stale?
    assert_equal "var(--green-500)", light.color
  end

  test "amber from six" do
    reading_at NOW - 6.minutes

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal :amber, light.state
    assert_predicate light, :stale?
    assert_equal "var(--status-amber)", light.color
  end

  test "red from ten" do
    reading_at NOW - 10.minutes

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal :red, light.state
    assert_predicate light, :stale?
    assert_equal "var(--coral-500)", light.color
  end

  test "none with no data" do
    light = Beacon::LoopLight.current(now: NOW)

    assert_equal :none, light.state
    assert_nil light.last_at
    assert_nil light.age_minutes
    assert_nil light.chip_text
  end

  test "devicestatus wins over readings when both exist" do
    skip "the ring buffer table lands in P3-T3" unless Object.const_defined?(:DeviceStatusDocument)

    reading_at NOW - 40.minutes
    DeviceStatusDocument.create!(recorded_at: NOW - 2.minutes, source_uid: "ds-1",
                                 document: { "device" => "Trio" })

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal :green, light.state
    assert_equal NOW - 2.minutes, light.last_at
  end

  test "readings decide when no devicestatus document exists" do
    reading_at NOW - 3.minutes

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal :green, light.state
    assert_equal NOW - 3.minutes, light.last_at
  end

  test "chip and tooltip texts per state" do
    reading_at NOW - 3.minutes
    green = Beacon::LoopLight.current(now: NOW)
    assert_equal "Loop ran 3 min ago", green.chip_text
    assert_equal "Loop ran 3 minutes ago", green.tooltip_text
    assert_equal "Loop ran 3 minutes ago.", green.aria_text

    GlucoseReading.delete_all
    reading_at NOW - 14.minutes
    red = Beacon::LoopLight.current(now: NOW)
    assert_equal "Loop hasn't run since 16:16", red.chip_text
    assert_equal "Loop hasn't run since 16:16", red.tooltip_text

    GlucoseReading.delete_all
    reading_at NOW - 7.minutes
    amber = Beacon::LoopLight.current(now: NOW)
    assert_equal "Loop last ran 7 min ago", amber.chip_text
    assert_equal "Loop last ran 7 minutes ago", amber.tooltip_text
  end

  test "one minute is a minute, and no minutes at all is just now" do
    reading_at NOW - 61.seconds
    assert_equal "Loop ran 1 minute ago", Beacon::LoopLight.current(now: NOW).tooltip_text

    GlucoseReading.delete_all
    reading_at NOW - 20.seconds
    just_now = Beacon::LoopLight.current(now: NOW)
    assert_equal "Loop ran just now", just_now.tooltip_text
    assert_equal "Loop ran just now", just_now.chip_text
  end

  test "the red clock is in the user's zone" do
    reading_at NOW - 30.minutes

    oslo = Beacon::LoopLight.current(now: NOW)
    assert_equal "Loop hasn't run since 16:00", oslo.chip_text

    @user.update!(timezone: "UTC")
    assert_equal "Loop hasn't run since 14:00", Beacon::LoopLight.current(now: NOW).chip_text
  end

  # "since 16:30" after a quiet night reads as this afternoon (SPEC §7.2).
  test "a light that went quiet yesterday says which day" do
    reading_at NOW - 1.day

    light = Beacon::LoopLight.current(now: NOW)
    assert_equal "Loop hasn't run since 20 Aug, 16:30", light.chip_text
    assert_equal "Loop hasn't run since 20 Aug, 16:30", light.tooltip_text
    assert_equal "Loop hasn't run since 20 Aug, 16:30", light.aria_text

    @user.update!(clock: "12h")
    assert_equal "Loop hasn't run since 20 Aug, 4:30 pm", Beacon::LoopLight.current(now: NOW).chip_text
  end

  # 23:58 in Oslo is 21:58 UTC, and 00:20 the next morning is 22:20 — the
  # same UTC date. The light's day is the user's.
  test "just past the user's midnight, yesterday's time gets its date" do
    last = Time.utc(2026, 8, 20, 21, 58)
    reading_at last

    light = Beacon::LoopLight.current(now: last + 22.minutes)
    assert_equal :red, light.state
    assert_equal "Loop hasn't run since 20 Aug, 23:58", light.chip_text
  end

  test "the red clock is in the user's own clock" do
    reading_at NOW - 30.minutes
    @user.update!(clock: "12h")

    light = Beacon::LoopLight.current(now: NOW)
    assert_equal "Loop hasn't run since 4:00 pm", light.chip_text
    assert_equal "Loop hasn't run since 4:00 pm", light.tooltip_text
    assert_equal "Loop hasn't run since 4:00 pm", light.aria_text
  end

  test "the etag changes when the light does" do
    reading_at NOW - 3.minutes

    assert_equal [ :green, 3 ], Beacon::LoopLight.current(now: NOW).etag
    assert_equal [ :amber, 7 ], Beacon::LoopLight.current(now: NOW + 4.minutes).etag
  end

  test "Current memoises the light for the length of one request" do
    reading_at NOW - 3.minutes
    travel_to NOW

    light = Current.loop_light

    assert_equal :green, light.state
    assert_same light, Current.loop_light
  ensure
    travel_back
  end

  # ---- Sidecar --------------------------------------------------------------
  #
  # Nothing arrives between polls, so the light asks the same question against
  # the clock that delivers: a poll cycle is five minutes, and the thresholds
  # allow one source cycle, one poll cycle and some slack before they worry.

  test "a poll-shaped wait is green, where a tighter threshold would not be" do
    sidecar!
    reading_at NOW - 12.minutes

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal :green, light.state
    assert_not light.stale?
  end

  test "one missed poll is amber, two is red" do
    sidecar!

    reading_at NOW - Beacon::LoopLight::SIDECAR_AMBER_FROM
    assert_equal :amber, Beacon::LoopLight.current(now: NOW).state

    GlucoseReading.delete_all
    reading_at NOW - Beacon::LoopLight::SIDECAR_RED_FROM
    assert_equal :red, Beacon::LoopLight.current(now: NOW).state
  end

  # The thresholds follow the cadence rather than being numbers of their own,
  # so changing the schedule cannot leave the light describing the old one.
  test "the thresholds come from the sync cadence" do
    assert_equal Nightscout::Sync::EVERY * 3, Beacon::LoopLight::SIDECAR_AMBER_FROM
    assert_equal Nightscout::Sync::EVERY * 5, Beacon::LoopLight::SIDECAR_RED_FROM
    assert_equal 15.minutes, Beacon::LoopLight::SIDECAR_AMBER_FROM
    assert_equal 25.minutes, Beacon::LoopLight::SIDECAR_RED_FROM
  end

  test "the words name Nightscout, and the tooltip says how often we look" do
    sidecar!
    reading_at NOW - 3.minutes

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal "Newest reading 3 min ago", light.chip_text
    assert_equal "Newest reading from Nightscout 3 minutes ago · Diaberry checks every 5 minutes",
                 light.tooltip_text
    assert_no_match(/Loop/, light.tooltip_text)
  end

  # "Checked 9 min ago" over a reading nine minutes old was true about the data
  # and false about the word: Diaberry had checked four minutes before. The
  # sentence names what the number measures.
  test "the Sidecar sentence names the reading's age, not a check" do
    sidecar!
    reading_at NOW - 20.seconds

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal "Newest reading just now", light.chip_text
    assert_no_match(/Checked/, light.tooltip_text)
  end

  # The words say "reading", so the number has to be a reading's. Default
  # mode's devicestatus-first rule stays where the words say "Loop ran".
  test "in Sidecar the light reads glucose readings, never devicestatus" do
    sidecar!
    reading_at NOW - 9.minutes
    DeviceStatusDocument.create!(recorded_at: NOW - 1.minute, source_uid: "ds-sidecar",
                                 document: { "device" => "Trio" })

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal NOW - 9.minutes, light.last_at
    assert_equal 9, light.age_minutes
  end

  test "a stopped Nightscout still says so, by the clock" do
    sidecar!
    reading_at NOW - 40.minutes

    light = Beacon::LoopLight.current(now: NOW)

    assert_equal :red, light.state
    assert_match(/\ANo readings from Nightscout since \d\d:\d\d/, light.tooltip_text)
  end

  private

  def sidecar!
    @user.update!(source_mode: "sidecar")
    Current.user = @user.reload
  end

  def reading_at(at)
    GlucoseReading.import([ { measured_at: at, value_mgdl: 120, day: at.to_date,
                              source_uid: "r-#{at.to_i}" } ])
  end
end
