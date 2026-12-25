require "test_helper"

# Ignore, with an expiry (SPEC §3.22, §8.4.2). Ignoring is not deleting: the
# rule keeps running, and a thing that is still true in three months says so
# again. Someone who ignores it twice has answered the question.
class PatternMuteTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  test "a first ignore lasts a season" do
    mute = PatternMute.ignore!("low_days")

    assert_equal TODAY + 90, mute.muted_until
    assert_equal "low_days", mute.rule
    assert_equal "", mute.subject
    assert mute.active?
  end

  test "a second ignore, after the first has run out, lasts a year" do
    PatternMute.ignore!("low_days")

    travel_to Time.utc(2026, 8, 21, 12) + 91.days
    assert_not PatternMute.find_by(rule: "low_days").active?

    mute = PatternMute.ignore!("low_days")

    assert_equal Current.today + 365, mute.muted_until
    assert_equal 1, PatternMute.count, "the same key, extended, not a second row"
  end

  test "pressing ignore on a pattern that is already gone changes nothing" do
    first = PatternMute.ignore!("low_days")

    travel_to Time.utc(2026, 8, 21, 12) + 30.days
    again = PatternMute.ignore!("low_days")

    assert_equal first.muted_until, again.muted_until,
                 "a row already ignored must not have its clock restarted"
  end

  test "the key is the rule and its subject, so two afternoons apart are two mutes" do
    PatternMute.ignore!("time_of_day_highs", "afternoon")
    PatternMute.ignore!("time_of_day_highs", "evening")

    assert_equal 2, PatternMute.count
    assert_equal [ "afternoon", "evening" ], PatternMute.order(:subject).pluck(:subject)
  end

  test "the same rule and subject cannot be stored twice" do
    PatternMute.ignore!("time_of_day_highs", "afternoon")

    assert_raises ActiveRecord::RecordNotUnique do
      PatternMute.insert!({ rule: "time_of_day_highs", subject: "afternoon",
                            muted_until: TODAY + 90, created_at: Time.current,
                            updated_at: Time.current })
    end
  end

  test "active is today inclusive: an ignore does not lapse on its last day" do
    PatternMute.ignore!("low_days")
    PatternMute.find_by(rule: "low_days").update!(muted_until: TODAY)

    assert_equal 1, PatternMute.active.count
    assert PatternMute.find_by(rule: "low_days").active?

    PatternMute.find_by(rule: "low_days").update!(muted_until: TODAY - 1)

    assert_equal 0, PatternMute.active.count
  end

  test "an ignore is today's until the day turns in the person's own zone, then settled" do
    @user.update!(timezone: "America/New_York")
    Current.user = @user.reload
    travel_to Time.utc(2026, 8, 21, 23)
    PatternMute.ignore!("low_days", "night")
    assert_equal({ settled: [], today: [ %w[low_days night] ] }, PatternMute.standing)

    travel_to Time.utc(2026, 8, 22, 3, 59)
    assert_equal [ %w[low_days night] ], PatternMute.standing[:today], "still the evening of the 21st there"

    travel_to Time.utc(2026, 8, 22, 4, 1)
    assert_equal({ settled: [ %w[low_days night] ], today: [] }, PatternMute.standing)
  end

  test "ignoring again after the season is an ignore of that day" do
    PatternMute.ignore!("low_days", "night")
    travel 91.days
    PatternMute.ignore!("low_days", "night")

    assert_equal [ %w[low_days night] ], PatternMute.standing[:today]
  end

  test "the engine gets every live ignore, and no expired one" do
    PatternMute.ignore!("low_days")
    PatternMute.ignore!("time_of_day_highs", "afternoon")
    PatternMute.create!(rule: "choppy_days", subject: "", muted_until: TODAY - 1)

    assert_equal [ [ "low_days", "" ], %w[time_of_day_highs afternoon] ], PatternMute.standing[:today].sort
    assert_empty PatternMute.standing[:settled]
  end
end
