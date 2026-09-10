require "test_helper"

# One extra look at Nightscout, timed to the reading due next (SPEC §5.5).
#
# A sensor and the poll are both five-minute cycles, so the gap between them is
# a constant: unlucky by forty seconds means every reading is fetched nearly
# five minutes old, forever. The chase asks for one more sync when the next
# reading should have landed, and stands down after two empty retries so the
# cron underneath stays the thing that catches a skipped reading.
class Nightscout::ChaseTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 14, 5, 30)

  setup do
    Nightscout::Chase.clear!
    @user = create_user(timezone: "UTC")
    Current.user = @user
  end

  test "with no readings at all there is nothing to chase" do
    assert_nil Nightscout::Chase.plan!(now: NOW)
    assert_nil Nightscout::Chase.due_at(now: NOW)
  end

  test "a new reading books the next look for when its successor is due" do
    reading_at NOW - 30.seconds

    due = Nightscout::Chase.plan!(now: NOW)

    assert_equal NOW - 30.seconds + Nightscout::Sync::EVERY + Nightscout::Chase::SLACK, due
    assert_equal due, Nightscout::Chase.due_at(now: NOW)
  end

  # A reading that only reached Nightscout late says the next one will be late
  # too; asking the moment it is nominally due finds nothing.
  test "a reading that arrived late is chased a minute from now, not in the past" do
    reading_at NOW - 8.minutes

    due = Nightscout::Chase.plan!(now: NOW)

    assert_equal NOW + Nightscout::Chase::RETRY_AFTER, due
  end

  test "an empty look retries a minute later, twice, then hands back to the cron" do
    reading_at NOW - 30.seconds
    Nightscout::Chase.plan!(now: NOW)

    # The chase runs at its due time and finds nothing new.
    first_due = Nightscout::Chase.due_at(now: NOW)
    Nightscout::Chase.begin!
    assert_equal first_due + Nightscout::Chase::RETRY_AFTER, Nightscout::Chase.plan!(now: first_due)

    second_due = first_due + Nightscout::Chase::RETRY_AFTER
    Nightscout::Chase.begin!
    assert_equal second_due + Nightscout::Chase::RETRY_AFTER, Nightscout::Chase.plan!(now: second_due)

    third_due = second_due + Nightscout::Chase::RETRY_AFTER
    Nightscout::Chase.begin!
    assert_nil Nightscout::Chase.plan!(now: third_due), "a third empty look should stand down"
    assert_nil Nightscout::Chase.due_at(now: third_due)
  end

  test "a reading found on a retry starts the count again" do
    reading_at NOW - 30.seconds
    Nightscout::Chase.plan!(now: NOW)
    first_due = Nightscout::Chase.due_at(now: NOW)
    Nightscout::Chase.begin!
    Nightscout::Chase.plan!(now: first_due)

    # The retry lands the reading that was late.
    at = NOW - 30.seconds + 5.minutes
    reading_at at
    retry_at = first_due + Nightscout::Chase::RETRY_AFTER
    Nightscout::Chase.begin!

    assert_equal at + Nightscout::Sync::EVERY + Nightscout::Chase::SLACK,
                 Nightscout::Chase.plan!(now: retry_at)
  end

  # The cron keeps running underneath. A poll that lands between a chase being
  # booked and its due time must not book a second one for the same reading.
  test "a chase already on its way is not booked twice" do
    reading_at NOW - 30.seconds
    Nightscout::Chase.plan!(now: NOW)

    assert_nil Nightscout::Chase.plan!(now: NOW + 2.minutes)
    assert_nil Nightscout::Chase.plan!(now: NOW + 4.minutes)
  end

  test "beginning the pending chase clears it, so the run can book the next" do
    reading_at NOW - 30.seconds
    Nightscout::Chase.plan!(now: NOW)

    Nightscout::Chase.begin!

    assert_nil Nightscout::Chase.due_at(now: NOW)
  end

  # Solid Cache is the store in production, and a marker that was evicted is
  # allowed to cost one duplicate chase — never a missed poll, never an error.
  test "a lost marker degrades to booking again" do
    reading_at NOW - 30.seconds
    Nightscout::Chase.plan!(now: NOW)
    Rails.cache.delete(Nightscout::Chase::KEY)

    assert_not_nil Nightscout::Chase.plan!(now: NOW + 1.minute)
  end

  private

  def reading_at(at)
    GlucoseReading.import([ { measured_at: at, value_mgdl: 120, day: at.to_date,
                              source_uid: "r-#{at.to_i}" } ])
  end
end
