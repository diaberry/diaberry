require "test_helper"

# Who the onboarding tour is offered to (SPEC §8.13).
class TourTest < ActiveSupport::TestCase
  MAC = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) " \
        "Chrome/124.0.0.0 Safari/537.36"
  IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 " \
           "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
  ANDROID_PHONE = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) " \
                  "Chrome/124.0.0.0 Mobile Safari/537.36"
  ANDROID_TABLET = "Mozilla/5.0 (Linux; Android 14; SM-X710) AppleWebKit/537.36 (KHTML, like Gecko) " \
                   "Chrome/124.0.0.0 Safari/537.36"

  def offered?(user, agent = MAC) = Tour.offered?(user: user, user_agent: agent)
  def available?(user, agent = MAC) = Tour.available?(user: user, user_agent: agent)

  test "a person who has just finished setup, on a computer, is offered it" do
    user = create_user(setup_finished_at: Time.current)

    assert offered?(user)
    assert available?(user)
  end

  test "nobody is offered it before the setup screen has finished" do
    user = create_user(setup_finished_at: nil)

    assert_not offered?(user), "the first session belongs to the setup screen"
    assert_not available?(user)
  end

  test "nobody is offered it with nobody signed in" do
    assert_not offered?(nil)
    assert_not available?(nil)
  end

  test "an ended tour is not offered again, but is still there to restart" do
    user = create_user(setup_finished_at: 2.days.ago, tour_finished_at: 1.day.ago)

    assert_not offered?(user)
    assert available?(user), "Profile's restart is drawn for this person"
  end

  test "a phone is never offered it and never sets the flag, so a later computer is" do
    user = create_user(setup_finished_at: Time.current)

    [ IPHONE, ANDROID_PHONE ].each do |agent|
      assert_not offered?(user, agent)
      assert_not available?(user, agent)
    end
    assert_nil user.tour_finished_at
    assert offered?(user, MAC)
  end

  test "a tablet is left to the stylesheet, which can see a pointer" do
    # An iPad sends a Mac's agent and an Android tablet drops "Mobile"; the
    # server cannot tell either from a computer (SPEC §7.5).
    user = create_user(setup_finished_at: Time.current)

    assert offered?(user, ANDROID_TABLET)
  end

  test "the card greets the first word of the name" do
    named = Struct.new(:name)

    assert_equal "Mia", Tour.first_name(named.new("Mia Molvik"))
    assert_equal "Mia", Tour.first_name(named.new("  Mia   Molvik "))
    assert_equal "Cher", Tour.first_name(named.new("Cher"))
  end

  # The account's own validation will not let a name be blank, but the card
  # must not be the thing that breaks if one ever is.
  test "an account with no name is greeted all the same" do
    nameless = Struct.new(:name)

    assert_equal "there", Tour.first_name(nameless.new("  "))
    assert_equal "there", Tour.first_name(nameless.new(nil))
    assert_equal "there", Tour.first_name(nil)
  end
end
