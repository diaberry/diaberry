require "application_system_test_case"

# The ring's tooltip waits half a second before believing you meant it
# (SPEC §7.2).
class LoopLightSystemTest < ApplicationSystemTestCase
  setup do
    # The subject here is the half-second dwell, not the words. Default mode so
    # the sentence is the loop's one; `source_mode` defaults to sidecar.
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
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

  # On the profile the ring used to be repainted `currentColor` to keep it from
  # stacking with the current-page marker — which threw the light's own colour
  # away. An amber ring turned green the moment you opened the profile, which is
  # the one page where a person has gone looking for exactly that answer.
  test "the ring keeps its own colour on the profile" do
    GlucoseReading.delete_all
    seed_a_reading(at: 25.minutes.ago)

    visit diary_path
    assert_selector ".avatar-button[data-loop=red]"
    on_diary = ring_colour

    visit profile_path
    assert_selector ".avatar-button[data-loop=red]"

    assert_equal on_diary, ring_colour, "the profile repainted a red ring"

    # And a red ring on the profile still differs from a green one there: the
    # old rule made every state render identically on this page.
    GlucoseReading.delete_all
    seed_a_reading(at: 2.minutes.ago)
    visit profile_path
    assert_selector ".avatar-button[data-loop=green]"

    assert_not_equal on_diary, ring_colour,
                     "red and green drew the same ring on the profile"
  end

  # A gap needs a flex box to sit in: `.chip--loop` asked for one and `.chip`,
  # further down the stylesheet and just as specific, kept the chip an
  # inline-block — so the dot sat flush against the L of "Loop" (SPEC §7.2).
  test "the chip's dot keeps clear of its sentence" do
    visit profile_path

    assert_selector ".chip--loop"

    space = page.evaluate_script(<<~JS)
      (() => {
        const chip = document.querySelector(".chip--loop")
        const dot = chip.querySelector(".dot")
        const words = [ ...chip.childNodes ]
          .find(node => node.nodeType === Node.TEXT_NODE && node.textContent.trim())
        const range = document.createRange()
        range.selectNodeContents(words)
        return Math.round(range.getBoundingClientRect().left - dot.getBoundingClientRect().right)
      })()
    JS

    assert_operator space, :>=, 6, "the dot is touching the sentence"
  end

  def ring_colour
    page.evaluate_script(
      "getComputedStyle(document.querySelector('.avatar-button')).boxShadow")
  end

  private

  def seed_a_reading(at: 2.minutes.ago)
    GlucoseReading.import([ { measured_at: at, value_mgdl: 120, day: Current.today,
                              source_uid: "loop-light-1" } ])
    DayStat.recompute(Current.today, user: @user)
  end
end
