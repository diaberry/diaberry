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

  def status(made_at: nil, updater: true, key: nil, hosted: false, kept_at: nil)
    Backup::Status.new(made_at: made_at, updater: updater, key: key, hosted: hosted, key_kept_at: kept_at)
  end

  def notice(raw = nil, **status_args) = Backup::Notice.from_cookie(raw, status(**status_args))

  STOPPED = Time.utc(2026, 11, 22, 3, 30)
  FRESH = Time.utc(2026, 11, 27, 3, 30)

  # Working backups, locked with a classical key: the offer of a post-quantum one.
  def key_notice(raw = nil) = notice(raw, made_at: FRESH, key: :classical)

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
    assert_equal "Run diaberry-backup on the server once. It shows a backup key a single time.", notice.body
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
    [ notice, notice(made_at: STOPPED), key_notice ].each do |card|
      assert_no_match(/[—–]/, card.title)
      assert_no_match(/[—–]/, card.body)
    end
  end

  # ---- the offer of a post-quantum key (SPEC §13.3) ---------------------------

  test "working backups with a classical key put the offer in the card" do
    offer = key_notice

    assert_equal :key, offer.kind
    assert_predicate offer, :show?
    assert_equal "Your backups can be made safer for the future", offer.title
    assert_equal "Run diaberry-backup --new-key on the server. Older backups still need your old key.", offer.body
  end

  test "there is no offer for a post-quantum key, for a key nobody can place, or where no updater reports" do
    assert_not_predicate notice(made_at: FRESH, key: :post_quantum), :show?
    assert_not_predicate notice(made_at: FRESH, key: nil), :show?
    assert_not_predicate notice(made_at: FRESH, key: :classical, updater: false), :show?
  end

  test "a card is one card: title and one sub line, from en.yml" do
    [ notice, notice(made_at: STOPPED), key_notice ].each do |card|
      assert_equal 2, [ card.title, card.body ].compact.size
      assert_not_includes card.title + card.body, "translation missing"
    end
  end

  test "backups that stopped are the card, and the offer is not" do
    stopped = notice(made_at: STOPPED, key: :classical)

    assert_equal :stale, stopped.kind
    assert_equal "Backups have stopped", stopped.title
  end

  # Closing the offer must never be able to silence a warning, which is the one
  # reason the offer has a date of its own.
  test "closing the offer waits a week, on its own date" do
    closed = key_notice.dismissed(NOW)

    assert_equal NOW + 7.days, closed.key_show_after
    assert_nil closed.show_after, "the backups' own date is untouched"
    assert_not_predicate closed, :show?
    assert closed.show?(NOW + 7.days), "back on the day the week is up, and never gone for good"
  end

  test "a Close given to the offer does not hide the card when backups stop" do
    closed = key_notice.dismissed(NOW)
    cookie = closed.to_cookie

    travel 2.days
    stopped = notice(cookie, made_at: STOPPED)
    assert_equal :stale, stopped.kind
    assert_predicate stopped, :show?, "a warning is not closed by closing an offer"
  end

  test "and a Close given to the warning does not hide the offer" do
    cookie = notice(made_at: STOPPED).dismissed(NOW).to_cookie

    assert_predicate key_notice(cookie), :show?
  end

  test "the controller, which has no status, can close either one by name" do
    from_cookie = Backup::Notice.from_cookie(nil)

    assert_equal NOW + 7.days, from_cookie.dismissed(NOW, kind: "key").key_show_after
    assert_nil from_cookie.dismissed(NOW, kind: "key").show_after
    assert_equal NOW + 7.days, from_cookie.dismissed(NOW, kind: nil).show_after
    assert_equal NOW + 7.days, from_cookie.dismissed(NOW, kind: "anything else").show_after
    assert_nil from_cookie.dismissed(NOW, kind: "anything else").key_show_after
  end

  test "only the offer's own Close form carries a kind" do
    assert_equal({ kind: "key" }, key_notice.close_params)
    assert_equal({}, notice.close_params)
    assert_equal({}, notice(made_at: STOPPED).close_params)
  end

  test "the cookie keeps both dates, and is the old shape until the offer is closed" do
    assert_equal({ show_after: nil }, key_notice.to_cookie)

    both = key_notice.dismissed(NOW).to_cookie
    assert_equal({ show_after: nil, key_show_after: (NOW + 7.days).iso8601 }, both)

    read = key_notice(both)
    assert_equal NOW + 7.days, read.key_show_after
    assert_not_predicate read, :show?
  end

  test "an offer date that cannot be read shows the card, never hides it for good" do
    [ { "key_show_after" => "not a time" }, { "key_show_after" => [ 1 ] }, { key_show_after: nil } ].each do |raw|
      read = key_notice(raw)

      assert_nil read.key_show_after, raw.inspect
      assert_predicate read, :show?, raw.inspect
    end
  end

  # ---- a host with no terminal ------------------------------------------------

  def hosted_notice(**args) = notice(nil, updater: false, hosted: true, **args)

  test "a host with no terminal gets its own words, and a button where the command would be" do
    none = hosted_notice

    assert_predicate none, :show?
    assert_equal "Your diary isn't backed up yet", none.title
    assert_equal "Make a backup key and Diaberry starts keeping copies.", none.body
    assert_equal "Make a backup key", none.action
    assert_no_match(/diaberry-backup/, [ none.title, none.body, none.action ].join(" "))
  end

  test "backups that stopped, or never started, say the disk may be full and have no button" do
    stopped = hosted_notice(made_at: STOPPED, kept_at: NOW - 30.days)
    never = hosted_notice(kept_at: NOW - 4.days)

    assert_equal "Backups have stopped", stopped.title
    assert_equal "The last one was made on 22 November. Your disk may be full.", stopped.body
    assert_equal "Backups aren't working", never.title
    assert_equal "No copy has been made yet. Your disk may be full.", never.body
    assert_nil stopped.action
    assert_nil never.action
  end

  test "a first backup on its way, and a fresh one, show no card" do
    assert_not_predicate hosted_notice(kept_at: NOW - 1.hour), :show?
    assert_not_predicate hosted_notice(made_at: FRESH, kept_at: NOW - 1.day), :show?
  end

  test "the installer's card has no button, and none of the words of the other kind" do
    assert_nil notice.action
    assert_nil key_notice.action
    assert_equal "Nightly backups aren't on yet", notice.title
  end

  test "closing a hosted card is the same week as closing any other" do
    closed = hosted_notice.dismissed(NOW)

    assert_not_predicate closed, :show?
    assert closed.show?(NOW + 7.days)
  end

  test "every word of the hosted card exists, and none has a dash" do
    %w[none never stale].each do |kind|
      %w[title body].each do |part|
        text = I18n.t("backup.hosted.notice.#{kind}.#{part}", when: "on 22 November", raise: true)
        assert_no_match(/[—–]/, text)
      end
    end
    assert_no_match(/[—–]/, I18n.t("backup.hosted.notice.none.action", raise: true))
  end
end
