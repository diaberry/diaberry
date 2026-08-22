require "application_system_test_case"

class OnboardingFlowTest < ApplicationSystemTestCase
  test "a fresh install onboards, registers a passkey and lands in the diary" do
    with_virtual_authenticator do
      onboard_in_browser

      assert_text "You are in, Mia."
      click_on "Open my diary"

      assert_current_path root_path
      assert_selector ".tabs a[aria-current=page]", text: "Diary"
      assert_equal 1, Passkey.count
      assert_equal "Mia Molvik", User.sole_user.name
      assert_equal "t1", User.sole_user.diabetes_type
    end
  end

  test "the second visit needs the passkey, and the passkey works" do
    with_virtual_authenticator do
      onboard_in_browser
      assert_text "You are in, Mia."

      click_on "Open my diary"
      assert_current_path root_path

      forget_this_browser
      visit diary_path
      # Turbo can paint a cached preview first, so wait for the real page.
      assert_text "Welcome back."
      assert_current_path new_session_path

      click_on "Sign in with your passkey"

      assert_current_path root_path
    end
  end

  test "onboarding is gone once the account exists" do
    with_virtual_authenticator do
      onboard_in_browser
      click_on "Open my diary"
    end

    visit onboarding_path

    assert_no_text "Diabetes data, made simple."
  end

  test "the progress ring fills as the wizard advances" do
    visit onboarding_path(step: "name")
    first_dash = ring_progress

    fill_in "onboarding[name]", with: "Mia Molvik"
    click_on "Continue"
    assert_selector "h1", text: "Make Diaberry yours."

    assert_operator ring_progress, :>, first_dash
  end

  # Turbo can swap the document out from under a node between finding it and
  # reading it, so this reads again rather than failing.
  def ring_progress
    attempts = 0
    begin
      find(".berry-ring circle:last-of-type")[:"stroke-dasharray"].split(" ").first.to_f
    rescue Selenium::WebDriver::Error::StaleElementReferenceError,
           Selenium::WebDriver::Error::UnknownError
      # Three tries was not always enough when the whole suite runs and the
      # machine is busy; the node can go stale twice in a row.
      raise if (attempts += 1) > 8
      sleep 0.25
      retry
    end
  end

  test "the target range preview recolours as the band moves" do
    visit onboarding_path(step: "target")

    assert_selector "#range-low", text: "3.9 mmol/L"
    in_range_before = all("circle[fill*='green-500']").size

    12.times do |i|
      find("button[value='low_up']").click
      assert_selector "#range-low", text: format("%.1f mmol/L", 4.0 + i * 0.1)
    end

    assert_operator all("circle[fill*='green-500']").size, :<, in_range_before
  end
  # The three lines take turns. `.onboard__intro span` sets the animation
  # shorthand, which resets animation-delay, and at (0,1,1) it outranked the
  # bare per-line classes — so all three started together, on top of each other.
  # Their delays are the thing to check: sampling the fades races the wizard,
  # which moves itself on at 5.6s.
  test "the intro's lines take turns rather than starting together" do
    visit onboarding_path(step: "intro")
    assert_selector ".onboard__intro"

    lines = page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".onboard__intro span")].map(s => {
        const c = getComputedStyle(s)
        return { delay: c.animationDelay, duration: c.animationDuration, name: c.animationName }
      })
    JS

    assert_equal %w[0s 1.7s 3.4s], lines.map { it["delay"] }
    assert_equal [ "ob-line" ] * 3, lines.map { it["name"] }
    # 1.9s each, 1.7s apart: only the cross-fade overlaps.
    assert_equal [ "1.9s" ] * 3, lines.map { it["duration"] }

    # Leave deliberately: the intro moves the wizard on by itself, and a timer
    # left pending navigates whichever test runs next.
    visit onboarding_path(step: "name")
    assert_selector "h1", text: "What is your name?"
  end
  # A portrait photo in a round 96px frame has to be cropped, not squashed.
  # Where the machine can build a square variant this is moot; where it cannot,
  # the original arrives at the camera's aspect and object-fit does the work.
  test "an uploaded photo is cropped to its frame, not stretched" do
    visit onboarding_path(step: "name")
    fill_in "onboarding[name]", with: "Mia M"
    click_on "Continue"
    assert_selector "h1", text: "Make Diaberry yours."

    # From the temp directory, not the project: on macOS the browser is not
    # allowed to read the files under ~/Desktop, and the upload fails inside
    # Chrome with "the requested file could not be read".
    attach_file "onboarding[photo]", readable_copy_of("app/assets/images/icon-512.png"),
                make_visible: true
    assert_selector "img.photo--96"

    shown = page.evaluate_script(<<~JS)
      (() => {
        const img = document.querySelector("img.photo--96")
        const s = getComputedStyle(img)
        const r = img.getBoundingClientRect()
        return { fit: s.objectFit, width: Math.round(r.width), height: Math.round(r.height) }
      })()
    JS

    assert_equal "cover", shown["fit"]
    assert_equal shown["width"], shown["height"]
  end

  def readable_copy_of(path)
    copy = File.join(Dir.tmpdir, "diaberry-#{File.basename(path)}")
    FileUtils.cp(Rails.root.join(path), copy)
    copy
  end
end
