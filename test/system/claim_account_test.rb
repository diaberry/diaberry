require "application_system_test_case"

# The state `dev:seed_synthetic` leaves behind: data, an account, no passkey.
# It has to be openable, or the app is a brick.
class ClaimAccountTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    seed_one_day
  end

  def seed_one_day
    date = Current.today - 1
    midnight = date.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import((0...200).map { |i|
      { measured_at: midnight + (i * 5).minutes, value_mgdl: 120,
        source_uid: "c-#{i}", day: date }
    })
    DayStat.recompute(date, user: @user)
  end

  test "an account with no passkey can be claimed and lands in the diary" do
    with_virtual_authenticator do
      visit root_path

      assert_text "One thing left."
      assert_text "This Diaberry has your data but no passkey yet."

      click_on "Set up a passkey"

      assert_current_path root_path
      assert_selector ".tabs a[aria-current=page]", text: "Diary"
      assert_equal 1, Passkey.count

      # and it is a real passkey: it signs you back in afterwards
      forget_this_browser
      visit root_path
      assert_text "Welcome back to Diaberry."

      click_on "Sign in with your passkey"

      assert_current_path root_path
      assert_selector ".calendar--desktop"
    end
  end

  test "once claimed the sign in screen stops offering to set one up" do
    with_virtual_authenticator do
      visit root_path
      click_on "Set up a passkey"
      assert_selector ".tabs"

      forget_this_browser
      visit root_path

      assert_text "Welcome back to Diaberry."
      assert_no_text "One thing left."
    end
  end
end
