require "application_system_test_case"

# The ring's tooltip waits half a second before believing you meant it
# (SPEC §7.2).
class LoopLightSystemTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    seed_a_reading
    enrol_a_second_device
    sign_in_through_recovery
  end

  test "hovering the avatar for half a second opens the tooltip" do
    visit diary_path

    assert_selector ".avatar-button[data-loop=green]"
    assert_no_selector ".dwell__pop", visible: true

    find(".avatar-button").hover

    assert_selector ".dwell__pop", text: "Loop ran"
  end

  test "a quick pass does not" do
    visit diary_path

    find(".avatar-button").hover
    # Off again well inside the half second, the way a pointer crossing the
    # corner on its way to the profile would be.
    find(".app-header__mark").hover

    assert_no_selector ".dwell__pop", visible: true
  end

  private

  def seed_a_reading
    at = 2.minutes.ago
    GlucoseReading.import([ { measured_at: at, value_mgdl: 120, day: Current.today,
                              source_uid: "loop-light-1" } ])
    DayStat.recompute(Current.today, user: @user)
  end
end
