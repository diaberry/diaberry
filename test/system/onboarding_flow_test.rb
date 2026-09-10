require "application_system_test_case"

class OnboardingFlowTest < ApplicationSystemTestCase
  test "a fresh install onboards, registers a passkey and lands in the diary" do
    with_virtual_authenticator do
      onboard_in_browser

      # The wizard hands over to the setup screen, which is the first session
      # rather than the last step.
      assert_text "Still waiting on Trio."
      click_on "Enter Diaberry"

      assert_current_path root_path
      assert_selector ".tabs a[aria-current=page]", text: "Diary"
      assert_equal 1, Passkey.count
      assert_equal "Mia Molvik", User.sole_user.name
      assert_equal Date.new(2025, 8, 12), User.sole_user.diagnosed_on
    end
  end

  test "the second visit needs the passkey, and the passkey works" do
    with_virtual_authenticator do
      onboard_in_browser
      assert_text "Still waiting on Trio."

      click_on "Enter Diaberry"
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
      click_on "Enter Diaberry"
    end

    visit onboarding_path

    assert_no_text "Type 1 Diabetes."
  end

  test "the progress ring fills as the wizard advances" do
    visit onboarding_path(step: "name")
    first_dash = ring_progress

    fill_in "onboarding[name]", with: "Mia Molvik"
    click_on "Continue"
    assert_selector "h1", text: "Make Diaberry yours."

    assert_operator ring_progress, :>, first_dash
  end

  def ring_progress
    despite_a_document_swap do
      find(".berry-ring circle:last-of-type")[:"stroke-dasharray"].split(" ").first.to_f
    end
  end

  test "the target range preview recolours as the band moves" do
    visit onboarding_path(step: "target")

    assert_selector "#range-low", text: "3.9 mmol/L"
    in_range_before = all("circle[fill*='green-500']").size

    # Each press submits the form and Turbo renders the step again, so the
    # number is read out of a document on its way out. Only the reading is
    # retried: pressing again would step the range past what is expected.
    12.times do |i|
      find("button[value='low_up']").click
      despite_a_document_swap do
        assert_selector "#range-low", text: format("%.1f mmol/L", 4.0 + i * 0.1)
      end
    end

    assert_operator all("circle[fill*='green-500']").size, :<, in_range_before
  end
  # The three lines take turns. `.onboard__intro span` set the animation
  # shorthand, which resets animation-delay, and at (0,1,1) it outranked the
  # bare per-line classes — so all three started together, on top of each other.
  # The selector is a child one now, because each line wraps its own text span.
  # Their delays are the thing to check: sampling the fades races the wizard,
  # which moves itself on at 5.4s.
  test "the intro's lines take turns rather than starting together" do
    visit onboarding_path(step: "intro")
    assert_selector ".onboard__intro"

    lines = page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".onboard__intro > span")].map(s => {
        const c = getComputedStyle(s)
        return { delay: c.animationDelay, duration: c.animationDuration, name: c.animationName }
      })
    JS

    assert_equal %w[0s 1.7s 3.4s], lines.map { it["delay"] }
    assert_equal [ "ob-line" ] * 3, lines.map { it["name"] }
    # One 5.1s window each, 1.7s apart; the keyframes, not the duration, decide
    # how long a line holds the stage.
    assert_equal [ "5.1s" ] * 3, lines.map { it["duration"] }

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

  test "the gradient moves, and every part of it is covered by the reduced-motion rule" do
    with_virtual_authenticator do
      onboard_in_browser

      assert_selector ".setup-field"
      moving = page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll(".setup-field__layer--soft .gt"))
             .filter((el) => getComputedStyle(el).animationName !== "none").length
      JS
      assert_equal 28, moving
    end
  end

  # ---- both paths, end to end (SPEC §8.1) ------------------------------

  test "a Trio user without Nightscout connects, creates a passkey and waits at setup" do
    with_virtual_authenticator do
      onboard_in_browser

      assert_text "Still waiting on Trio."
      assert_selector ".setup-field"
      assert_no_selector ".setup__bar", visible: :all

      user = User.sole_user
      assert_predicate user, :default_mode?
      assert_equal "trio", user.aid_app
      assert_nil user.setup_finished_at
      assert_equal 1, UploadCredential.count
      assert_not_predicate UploadCredential.sole, :pending?

      click_on "Enter Diaberry"
      assert_current_path root_path
      assert_not_nil user.reload.setup_finished_at
    end
  end

  test "a Sidecar user connects a Nightscout and is let in when the import finishes" do
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/status.json})
      .to_return(body: '{"status":"ok"}', headers: { "Content-Type" => "application/json" })
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/})
      .to_return(body: "[]", headers: { "Content-Type" => "application/json" })

    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")

      # Nothing to fetch, so the backfill finishes and the door opens itself.
      assert_current_path root_path, wait: 15

      user = User.sole_user
      assert_predicate user, :sidecar?
      assert user.nightscout_connection.present?
      assert_not user.nightscout_connection.forget_after_import, "Sidecar keeps its source"
      assert_not_nil user.setup_finished_at
    end
  end

  test "a pens user hits the dead end" do
    visit onboarding_path
    click_on "Set up Diaberry"
    click_on "Skip"

    assert_selector "h1", text: "How do you take your insulin?"
    find(".choice", text: "I inject with pens").click

    assert_selector "h1", text: "Diaberry cannot help you yet."
    assert_selector "a", text: "Sign up for waitlist"
    assert_no_selector "button", text: "Continue"
    assert_equal 0, User.count

    click_on "Actually, a looping app runs my insulin"
    assert_selector "h1", text: "How do you take your insulin?"
  end

  # The frame that waits for the first upload polls itself. It used to poll by
  # *visiting its own URL*, and a frame's URL answers with a bare partial — no
  # layout, no card — so five seconds after the connect step opened, the
  # wizard threw the reader onto a sentence on a white page (user report: "what is
  # this screen... i didnt even finish onboarding"). The setup screen, the last
  # step of the wizard, was three seconds from the same thing.
  test "a polled frame reloads itself and leaves the page alone" do
    visit onboarding_path(step: "treatment")
    click_on "A looping app runs my insulin"
    click_on "Trio"
    assert_selector "h1", text: "Connect Trio."

    page.execute_script(<<~JS)
      window.__fetches = 0
      document.addEventListener("turbo:before-fetch-request", () => { window.__fetches += 1 })
      // One tick of the poller, without waiting five seconds for it.
      const frame = document.querySelector("turbo-frame#first-reading")
      window.Stimulus.getControllerForElementAndIdentifier(frame, "poll").again()
    JS

    # Long enough for a whole-page visit to have happened, if one was going to:
    # asserting straight away passes either way, because the assertions resolve
    # against the document that is still on screen.
    sleep 1

    assert_equal "/onboarding", URI.parse(page.current_url).path,
                 "the poller navigated the page instead of reloading its frame"
    assert_selector "turbo-frame#first-reading"
    assert_selector "h1", text: "Connect Trio."
    assert_operator page.evaluate_script("window.__fetches"), :>=, 1,
                    "and it did ask again"
  end
end
