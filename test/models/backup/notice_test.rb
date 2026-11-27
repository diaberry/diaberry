require "test_helper"

# The card at the top of Profile (SPEC §8.8): when it shows, what it says, and
# the week that Close buys. Whether backups need attention is Backup::Status's
# decision and is tested there; this holds what the card does with it. The clock
# is 27 November 2026, 15:00 UTC.
class Backup::NoticeTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 11, 27, 15, 0)

  setup { travel_to NOW }

  teardown do
    travel_back
    Current.reset
  end

  def status(made_at: nil, updater: true) = Backup::Status.new(made_at: made_at, updater: updater)

  def notice(raw = nil, **status_args) = Backup::Notice.from_cookie(raw, status(**status_args))

  STOPPED = Time.utc(2026, 11, 22, 3, 30)
  FRESH = Time.utc(2026, 11, 27, 3, 30)

  # ---- when it shows ---------------------------------------------------------

  test "it shows when there is no archive, and when the newest is old" do
    assert_predicate notice, :show?
    assert_predicate notice(made_at: STOPPED), :show?
  end

  test "it does not show for a fresh backup" do
    assert_not_predicate notice(made_at: FRESH), :show?
  end

  test "it does not show when no updater reports, in either state" do
    assert_not_predicate notice(updater: false), :show?
    assert_not_predicate notice(made_at: STOPPED, updater: false), :show?
  end

  test "a notice with no status has nothing to say" do
    nothing = Backup::Notice.from_cookie(nil)

    assert_not_predicate nothing, :show?
    assert_nil nothing.title
    assert_nil nothing.body
  end

  # ---- Close -------------------------------------------------------------

  test "a week is the wait" do
    assert_equal 7.days, Backup::Notice::WAIT
  end

  test "closing it sets the return a week on, and the card is hidden until then" do
    closed = notice.dismissed(NOW)

    assert_equal NOW + 7.days, closed.show_after
    assert_not_predicate closed, :show?
    assert_not closed.show?(NOW + 7.days - 1.second)
    assert closed.show?(NOW + 7.days), "back on the day the week is up"
    assert closed.show?(NOW + 30.days), "and never gone for good"
  end

  test "the clock decides, as a cookie would across requests" do
    closed = notice.dismissed
    assert_not_predicate closed, :show?

    travel 6.days
    assert_not_predicate closed, :show?

    travel 2.days
    assert_predicate closed, :show?
  end

  test "closing it again buys another week, not a longer one" do
    twice = notice.dismissed(NOW).dismissed(NOW + 8.days)

    assert_equal NOW + 15.days, twice.show_after
  end

  test "a closed card stays closed while backups work, and the cookie is ignored" do
    closed_at_fresh = notice(made_at: FRESH).dismissed(NOW - 30.days)

    assert_not_predicate closed_at_fresh, :show?, "fresh: nothing to show"
  end

  # ---- the cookie --------------------------------------------------------

  test "the cookie holds a date and nothing else" do
    cookie = notice.dismissed(NOW).to_cookie

    assert_equal({ show_after: (NOW + 7.days).iso8601 }, cookie)
    assert_equal({ show_after: nil }, notice.to_cookie)
  end

  test "the cookie comes back as it went, whichever way its keys are spelled" do
    [ { show_after: (NOW + 3.days).iso8601 }, { "show_after" => (NOW + 3.days).iso8601 } ].each do |raw|
      read = notice(raw)

      assert_equal NOW + 3.days, read.show_after
      assert_not_predicate read, :show?
      assert read.show?(NOW + 3.days)
    end
  end

  test "a cookie that cannot be read shows the card, never hides it for good" do
    [ nil, "", "garbage", 42, [], [ 1 ], {}, { "show_after" => "not a time" }, { "show_after" => nil },
      { "show_after" => [ 1 ] }, { show_after: "2026-99-99" } ].each do |raw|
      read = notice(raw)

      assert_nil read.show_after, raw.inspect
      assert_predicate read, :show?, raw.inspect
    end
  end

  # ---- the words -----------------------------------------------------------

  test "no archive: not on yet" do
    assert_equal "Nightly backups aren't on yet", notice.title
    assert_equal "Run diaberry-backup on the server once. It shows a recovery key a single time.", notice.body
  end

  test "an old archive: stopped, with the date it was made" do
    stopped = notice(made_at: STOPPED)

    assert_equal "Backups have stopped", stopped.title
    assert_equal "The last one was made on 22 November. Run diaberry-backup on the server to see why.", stopped.body
  end

  # The stopped state is never "last night", because older than three days
  # never is.
  test "the date is always the on-a-date form" do
    [ Time.utc(2026, 11, 24, 14, 0), Time.utc(2026, 11, 1, 3, 0), Time.utc(2026, 1, 2, 3, 0) ].each do |at|
      assert_match(/\AThe last one was made on \d{1,2} [A-Z][a-z]+\. /, notice(made_at: at).body, at.to_s)
    end
  end

  test "neither title nor body has a dash in it" do
    [ notice, notice(made_at: STOPPED) ].each do |card|
      assert_no_match(/[—–]/, card.title)
      assert_no_match(/[—–]/, card.body)
    end
  end
end
