require "test_helper"

# The one line above the card, and the strict order it decides in (SPEC §7.2).
class Beacon::StatusLineTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 14, 30)

  # The 24-hour clock these were written for (SPEC §4.9).
  setup do
    @user = create_user(timezone: "UTC", aid_app: "trio", source_mode: "default", clock: "24h")
    Current.user = @user
  end

  test "a red loop says who has gone quiet, and since when" do
    line = line_for(light: light(:red, at: NOW - 25.minutes))

    assert_equal "Trio hasn't sent any readings to Diaberry since 14:05.", line.text
    assert_equal "Check the connection", line.cta_label
    assert_equal "/profile?manage=1", line.cta_path
    assert_equal :coral, line.tone
  end

  test "the red line says the time in the user's own clock" do
    @user.update!(clock: "12h")

    assert_equal "Trio hasn't sent any readings to Diaberry since 2:05 pm.",
                 line_for(light: light(:red, at: NOW - 25.minutes)).text
  end

  test "the red line says the day when it went quiet on an earlier one" do
    assert_equal "Trio hasn't sent any readings to Diaberry since 20 Aug, 14:05.",
                 line_for(light: light(:red, at: NOW - 1.day - 25.minutes)).text

    @user.update!(clock: "12h")
    assert_equal "Trio hasn't sent any readings to Diaberry since 20 Aug, 2:05 pm.",
                 line_for(light: light(:red, at: NOW - 1.day - 25.minutes)).text
  end

  test "in Sidecar the line names Nightscout" do
    @user.update!(source_mode: "sidecar")

    line = line_for(light: light(:red, at: NOW - 25.minutes))

    assert_equal "Nightscout hasn't sent any readings to Diaberry since 14:05.", line.text
  end

  # The red line is one sentence whatever else is true of the account. A second
  # one followed it where a share existed - "Anyone following you sees the same
  # gap." - and the maintainer cut it: it says what the first already implies, and it
  # was what made the line wrap on a phone.
  test "the red line says one thing and stops" do
    assert_equal "Trio hasn't sent any readings to Diaberry since 14:05.",
                 line_for(light: light(:red, at: NOW - 25.minutes)).text
  end

  test "on Profile the red line keeps its sentence and loses the CTA" do
    line = line_for(light: light(:red, at: NOW - 25.minutes), on_profile: true)

    assert_match(/hasn't sent any readings/, line.text)
    assert_nil line.cta_label
    assert_nil line.cta_path
  end

  test "a very low right now says treat it" do
    line = line_for(light: light(:green, at: NOW - 2.minutes), latest_reading: reading(50))

    assert_equal "You are very low right now. Treat it now.", line.text
    assert_nil line.cta_label
    assert_equal :coral, line.tone
  end

  test "a low right now says so more quietly" do
    line = line_for(light: light(:green, at: NOW - 2.minutes), latest_reading: reading(65))

    assert_equal "You are below your range right now.", line.text
  end

  test "in range draws nothing" do
    assert_nil line_for(light: light(:green, at: NOW - 2.minutes), latest_reading: reading(120))
  end

  test "amber draws nothing" do
    assert_nil line_for(light: light(:amber, at: NOW - 7.minutes))
    assert_nil line_for(light: light(:amber, at: NOW - 7.minutes), latest_reading: reading(50))
  end

  test "a low is silenced when the loop is amber" do
    # The reading is real and low, but nothing has arrived for seven minutes, so
    # "right now" would be a claim we cannot make.
    assert_nil line_for(light: light(:amber, at: NOW - 7.minutes), latest_reading: reading(50))
  end

  test "a low reading older than ten minutes is not right now" do
    line = line_for(light: light(:green, at: NOW - 2.minutes),
                    latest_reading: reading(50, at: NOW - 20.minutes))

    assert_nil line
  end

  test "on Profile the low line is absent" do
    assert_nil line_for(light: light(:green, at: NOW - 2.minutes),
                        latest_reading: reading(50), on_profile: true)
  end

  test "there is no sharing-failure line" do
    # The third case in the briefing was removed: the server cannot see its own
    # unreachability honestly, and there is no support destination.
    assert_nil line_for(light: light(:green, at: NOW - 2.minutes))
    assert_nil line_for(light: light(:none))
  end

  # ---- an answer waiting (SPEC §8.4.3) ----------------------------------

  test "one answer names the experiment, in the person's own words" do
    line = line_for(light: light(:green, at: NOW - 2.minutes),
                    unseen_answers: [ "Lowering my overnight basal" ])

    assert_equal "Your experiment on lowering my overnight basal has an answer.", line.text
    assert_equal "See it", line.cta_label
    assert_equal "/patterns#experiments", line.cta_path
    assert_equal :mint, line.tone
  end

  test "several are counted rather than listed" do
    line = line_for(light: light(:green, at: NOW - 2.minutes),
                    unseen_answers: [ "a", "b", "c" ])

    assert_equal "Three of your experiments have answers.", line.text
    assert_equal "See them", line.cta_label
  end

  test "nothing waiting draws nothing" do
    assert_nil line_for(light: light(:green, at: NOW - 2.minutes), unseen_answers: [])
  end

  test "a quiet loop still wins: a number nobody is updating is the worse news" do
    line = line_for(light: light(:red, at: NOW - 25.minutes),
                    unseen_answers: [ "lowering my overnight basal" ])

    assert_equal :coral, line.tone
    assert_match(/hasn't sent any readings/, line.text)
  end

  test "a low right now still wins" do
    line = line_for(light: light(:green, at: NOW - 2.minutes), latest_reading: reading(58),
                    unseen_answers: [ "lowering my overnight basal" ])

    assert_equal :coral, line.tone
    assert_equal "You are below your range right now.", line.text
  end

  test "an answer is said even when the loop has gone amber" do
    # It is not a claim about right now, so an uncertain present does not
    # silence it the way a low is silenced.
    line = line_for(light: light(:amber, at: NOW - 14.minutes),
                    unseen_answers: [ "lowering my overnight basal" ])

    assert_equal :mint, line.tone
  end

  private

  def line_for(light:, latest_reading: nil, on_profile: false, unseen_answers: [])
    travel_to NOW
    Beacon::StatusLine.for(user: @user, light: light, latest_reading: latest_reading,
                           on_profile: on_profile, unseen_answers: unseen_answers)
  ensure
    travel_back
  end

  def light(state, at: nil)
    age = at && ((NOW - at) / 60).floor
    Beacon::LoopLight::Reading.new(state: state, last_at: at, age_minutes: age)
  end

  def reading(mgdl, at: NOW - 2.minutes)
    GlucoseReading.new(measured_at: at, value_mgdl: mgdl, day: at.to_date)
  end
end
