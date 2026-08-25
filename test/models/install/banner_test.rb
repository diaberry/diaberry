require "test_helper"

# 7 days, then 14, then never again (SPEC §7.5).
class Install::BannerTest < ActiveSupport::TestCase
  setup { travel_to Time.utc(2026, 8, 19, 15, 30) }
  teardown { travel_back }

  test "a browser that has never seen it sees it" do
    banner = Install::Banner.from_cookie(nil)

    assert banner.show?
    assert_equal 0, banner.count
  end

  test "the first X buys a week, the second a fortnight, the third silence" do
    banner = Install::Banner.from_cookie(nil)

    first = banner.dismissed
    assert_equal 1, first.count
    assert_equal Time.current + 7.days, first.show_after
    refute first.show?
    refute first.gone_for_good?

    second = first.dismissed
    assert_equal 2, second.count
    assert_equal Time.current + 14.days, second.show_after
    refute second.show?
    refute second.gone_for_good?

    third = second.dismissed
    assert_equal 3, third.count
    assert_nil third.show_after, "there is no date to come back on"
    assert third.gone_for_good?
    refute third.show?
  end

  test "it comes back when its wait is over" do
    dismissed = Install::Banner.from_cookie(nil).dismissed

    refute dismissed.show?(Time.current + 6.days)
    assert dismissed.show?(Time.current + 7.days + 1.minute)
  end

  test "gone for good survives any amount of waiting" do
    gone = Install::Banner.from_cookie(nil).dismissed.dismissed.dismissed

    refute gone.show?(Time.current + 10.years)
  end

  test "it round-trips through the cookie" do
    dismissed = Install::Banner.from_cookie(nil).dismissed
    restored = Install::Banner.from_cookie(dismissed.to_cookie.stringify_keys)

    assert_equal 1, restored.count
    assert_equal dismissed.show_after.to_i, restored.show_after.to_i
    refute restored.show?
  end

  # A cookie that cannot be read is a cookie that says nothing, not one that
  # says "never show this again".
  test "a garbled cookie does not silence the banner" do
    assert Install::Banner.from_cookie("nonsense").show?
    assert Install::Banner.from_cookie({ "count" => "x", "show_after" => "soon" }).show?
  end

  test "a cookie claiming more dismissals than exist is still just gone" do
    banner = Install::Banner.from_cookie({ "count" => 99 })

    assert banner.gone_for_good?
    assert_equal Install::Banner::ASK_AT_MOST, banner.count
  end
end
