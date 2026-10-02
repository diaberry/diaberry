require "application_system_test_case"

# Every tab comes in with a short rise. A page Turbo has cached is drawn twice on
# a visit, the snapshot and then the fresh page, and the rise used to play for
# each: the page came up, was replaced by itself, and came up again.
class PageEntranceTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC", aid_app: "trio")
    Current.user = @user
    already_on_a_phone
    sign_in_through_recovery
    resize_to PHONE
  end

  test "a tab rises once the first time, with nothing cached" do
    visit diary_path
    watch_entrances

    assert_equal 1, entrances_after_clicking("Therapy")
  end

  test "and once on a repeat visit, when the cached page is drawn first" do
    visit diary_path
    watch_entrances
    entrances_after_clicking("Therapy")
    entrances_after_clicking("Diary")

    assert_equal 1, entrances_after_clicking("Therapy")
  end

  test "the profile rises once on a repeat visit too" do
    visit diary_path
    watch_entrances

    counts = 2.times.map do
      page.execute_script("window.__entrances = 0; window.__drawn = false")
      find(".avatar-button").click
      assert_selector ".avatar-button[aria-current='page']"
      wait_for_the_page_and_a_frame_after_it
      count = page.evaluate_script("window.__entrances")
      find(".period__pill--back").click
      assert_selector ".tabs a[aria-current='page']", text: "Diary"
      count
    end

    assert_equal [ 1, 1 ], counts, "first visit, then the repeat with a cached preview"
  end

  private

  # One listener on the document outlives every Turbo visit. `__drawn` goes true
  # when a page that is not a preview has been drawn.
  def watch_entrances
    page.execute_script(<<~JS)
      window.__entrances = 0
      window.__drawn = false
      document.addEventListener("animationstart", (e) => {
        if (e.animationName === "om-rise" && e.target.classList.contains("view-rise")) window.__entrances += 1
      }, true)
      document.addEventListener("turbo:render", () => {
        if (!document.documentElement.hasAttribute("data-turbo-preview")) window.__drawn = true
      })
    JS
  end

  def entrances_after_clicking(tab)
    page.execute_script("window.__entrances = 0; window.__drawn = false")
    click_on tab
    wait_for_the_page_and_a_frame_after_it
    page.evaluate_script("window.__entrances")
  end

  # An animation's start is reported a frame after the element is drawn, so
  # the count is only final a couple of frames after the fresh page lands.
  def wait_for_the_page_and_a_frame_after_it
    page.document.synchronize do
      raise Capybara::ExpectationNotMet, "the page was never drawn" unless page.evaluate_script("window.__drawn")
    end
    page.evaluate_async_script(<<~JS)
      const done = arguments[arguments.length - 1]
      requestAnimationFrame(() => requestAnimationFrame(() => done(true)))
    JS
  end
end
