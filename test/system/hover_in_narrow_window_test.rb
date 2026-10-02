require "application_system_test_case"

# Tapping Diary on a day's page lands on the diary with the cursor still where it
# clicked, and the period label under it filled in as if it had been chosen. A
# phone layout has no use for a hover fill, whatever pointer is attached, so
# below 700px the label only answers a press.
class HoverInNarrowWindowTest < ApplicationSystemTestCase
  TRANSPARENT = "rgba(0, 0, 0, 0)".freeze

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    already_on_a_phone
    sign_in_through_recovery
  end

  test "a cursor resting on the period label leaves it unfilled at phone width" do
    resize_to PHONE
    visit diary_path

    find(".period__label").hover

    assert_equal TRANSPARENT, label_fill
  end

  test "and fills it on a desktop window, where hover is how a pointer says what it is over" do
    visit diary_path

    find(".period__label").hover

    page.document.synchronize do
      raise Capybara::ExpectationNotMet, "the label never filled" if label_fill == TRANSPARENT
    end

    assert_not_equal TRANSPARENT, label_fill
  end

  private

  def label_fill
    page.evaluate_script("getComputedStyle(document.querySelector('.period__label')).backgroundColor")
  end
end
