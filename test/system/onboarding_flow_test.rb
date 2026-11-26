require "application_system_test_case"

class OnboardingFlowTest < ApplicationSystemTestCase
  # The import is a job, and the browser only enqueues it: performing it is
  # the test's to do, or the setup screen is tested against an import that
  # never ran.
  include ActiveJob::TestHelper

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

  # Which clock starts pressed depends on the timezone of the machine running
  # this, so only the press is asserted here; the guess is the integration
  # test's (SPEC §8.1).
  test "the clock pressed on the units screen is the account's" do
    with_virtual_authenticator do
      onboard_in_browser(clock: "13:30")

      assert_text "Still waiting on Trio."
      assert_equal "24h", User.sole_user.clock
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
      assert_text "Welcome back to Diaberry."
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

  test "a day that is still to come breathes, and the berry is not inside the frame" do
    with_virtual_authenticator do
      onboard_in_browser

      # A Trio with nothing to import: this week, and today waiting for its
      # first reading.
      assert_selector ".setup[data-setup-pulse=true] .setup-tile[data-state=waiting]"
      breathing = page.evaluate_script(<<~JS)
        getComputedStyle(document.querySelector(".setup-tile[data-state=waiting]")).animationName
      JS
      assert_equal "setup-breathe", breathing
      assert_no_selector "#setup-progress .berry-mark"
    end
  end

  # The frame reloads itself every three seconds. A reload that replaced the
  # grid would send every day back to the start of its breath, three seconds
  # in, which looks like something broken. Morphing keeps the nodes, so the day
  # a person was watching is the same day, however far along, after the poll
  # has been round.
  test "a poll does not restart the breathing" do
    with_virtual_authenticator do
      onboard_in_browser

      # `complete` lands after the frame's own first load, which replaces
      # rather than morphs; the day to watch is the one after that.
      assert_selector "turbo-frame#setup-progress[refresh=morph][complete]"
      page.execute_script(<<~JS)
        window.__day = document.querySelector(".setup-tile[data-state=waiting]")
        window.__reloads = 0
        document.addEventListener("turbo:frame-render", () => { window.__reloads += 1 })
      JS
      # Long enough for the poller to have gone round at least once.
      sleep 4

      assert_operator page.evaluate_script("window.__reloads"), :>=, 1, "the frame never reloaded"
      assert page.evaluate_script("document.querySelector('.setup-tile[data-state=waiting]') === window.__day"),
             "the reload replaced the grid instead of morphing it"
      running = page.evaluate_script(<<~JS)
        window.__day.getAnimations().some((a) => a.playState === "running" && a.currentTime > 3500)
      JS
      assert running, "the day's breath was restarted by the reload"
    end
  end

  # ---- both paths, end to end (SPEC §8.1) ------------------------------

  test "a Trio user without Nightscout connects, creates a passkey and waits at setup" do
    with_virtual_authenticator do
      onboard_in_browser

      assert_text "Still waiting on Trio."
      assert_selector ".setup__grid", visible: :all
      assert_no_selector "progress, [role=progressbar]", visible: :all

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

      # The door stays shut while the import is queued and unheard-from: it
      # used to open on exactly this state, which is how this test passed
      # without the job ever running.
      assert_selector "h1", text: "Setting up your Diaberry"
      assert_current_path onboarding_path(step: "setup")

      # Nothing to fetch, so the backfill finishes and the door opens itself.
      # Then the days appear one by one and the berry has its moment: a poll,
      # fourteen days at 160 ms, a pause and the walk in come to about ten
      # seconds, and none of them is shortened for a test.
      perform_enqueued_jobs
      assert_current_path root_path, wait: 25

      user = User.sole_user
      assert_predicate user, :sidecar?
      assert user.nightscout_connection.present?
      assert_not user.nightscout_connection.forget_after_import, "Sidecar keeps its source"
      assert_not_nil user.setup_finished_at
    end
  end

  # The screen a user was stuck on: a Trio user who has a Nightscout. The chips
  # have to answer a tap, and Continue has to leave.
  test "a Trio user with a Nightscout picks how much history to bring over" do
    visit onboarding_path
    click_on "Set up Diaberry"
    assert_selector "a", text: "Skip"
    click_on "Skip"
    find(".choice", text: "A looping app runs my insulin").click
    pick_trio
    click_on "Continue"

    assert_selector "h1", text: "Have you used Nightscout before?"
    find(".choice", text: "Yes, I have a Nightscout").click

    assert_selector "h1", text: "How much of your history should we bring over?"
    find("label.chip", text: "Last 3 months").click
    assert_selector "label.chip--on", text: "Last 3 months"
    assert_field "onboarding[nightscout_url]"

    # Continue with the fields empty is refused for the fields, not the range.
    click_on "Continue"
    assert_text "Paste the address and password of your Nightscout site."
    assert_selector "label.chip--on", text: "Last 3 months"

    find("label.chip", text: "Nothing, start fresh").click
    assert_selector "label.chip--on", text: "Nothing, start fresh"
    assert_no_field "onboarding[nightscout_url]"
    click_on "Continue"

    assert_selector "h1", text: "What is your name?"
  end

  # Sidecar's chips light off the radio alone — no round trip, nothing
  # re-rendered — so the browser has to be asked whether a tap shows. Two weeks
  # is lit before anyone touches it; the pick rides along with Continue.
  test "a Nightscout user picks how much history on the connect step, and the chip lights" do
    visit onboarding_path(step: "treatment")
    click_on "A looping app runs my insulin"
    assert_selector "h1", text: "Which AID app do you use right now?"
    settle_motion
    click_on "Give Diaberry a test drive first, via Nightscout"

    assert_selector "h1", text: "Where is your Nightscout?"
    assert_selector "label.chip", count: 3
    assert_no_selector "label.chip", text: "Nothing, start fresh"
    assert_checked_field "onboarding[import_range]", with: "2w", visible: :all
    lit, unlit = chip_colour("Last 2 weeks"), chip_colour("Everything I have")
    assert_not_equal lit, unlit, "two weeks is lit at first"

    find("label.chip", text: "Everything I have").click
    assert_checked_field "onboarding[import_range]", with: "all", visible: :all
    # The colours cross-fade; read them once they have arrived.
    settle_motion
    assert_equal lit, chip_colour("Everything I have"), "the tapped chip lights"
    assert_equal unlit, chip_colour("Last 2 weeks"), "and the old one goes out"
    # Nothing was posted: the address field is still empty and untouched.
    assert_field "onboarding[nightscout_url]", with: ""
  end

  def chip_colour(label)
    find("label.chip", text: label).style("color")["color"]
  end

  test "a pens user hits the dead end" do
    visit onboarding_path
    click_on "Set up Diaberry"
    click_on "Skip"

    assert_selector "h1", text: "How do you take your insulin?"
    find(".choice", text: "I inject with pens").click

    assert_selector "h1", text: "Diaberry does not support pens."
    assert_text "Pens are not supported and are not planned."
    assert_no_selector "a", text: "Sign up for waitlist"
    assert_no_selector "a[href^='http']"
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
    pick_trio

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

  # The ring used to be painted at its destination and then yanked back a
  # third of the way when SVG's own animation started — measured
  # `39.1 → 26.1 → 39.1`, which reads as a bounce (user report: "it goes from A to
  # B then in B it rolls back a bit"). A scripted keyframe applies before the
  # next paint, so there is no finished ring to snap back from.
  #
  # What that bug did, it did on every walk. On a slow CI runner one frame has
  # twice been read out of order (`26, 39, 27` where the ring only travels from
  # 26 to 39), and never on a laptop, even throttled and starved of CPU. So the
  # steps are walked up to three times and the test fails only when every walk
  # went backwards, with the frames of each in the message.
  test "the progress ring only ever goes forwards" do
    walks = []
    3.times do
      visit onboarding_path(step: "treatment")
      click_on "A looping app runs my insulin"
      assert_selector "h1", text: "Which AID app do you use right now?"

      watch_the_ring
      click_on "Trio"
      assert_selector "h1", text: "Connect Trio."
      sleep 1

      walks << page.evaluate_script("window.__ring")
      assert_operator walks.last.length, :>, 10, "nothing was measured"
      break unless ring_stepped_back?(walks.last)
    end

    assert_not ring_stepped_back?(walks.last),
               "the ring went backwards on all #{walks.length} walks: " \
               "#{walks.map(&:inspect).join(" / ")}"
  end

  # A pixel of rounding is not a step backwards; a third of the ring is.
  def ring_stepped_back?(frames)
    frames.each_cons(2).any? { |was, now| now < was - 1 }
  end

  # And it does not travel at all where nothing has travelled: pressing
  # something that answers in place used to walk it back to the step before
  # and fill it again.
  test "the progress ring stays put when the step does not change" do
    visit onboarding_path(step: "treatment")
    click_on "A looping app runs my insulin"
    pick_trio
    # After its own arrival has finished travelling: that one is allowed to.
    settle_motion

    watch_the_ring
    click_on "Set it up from another device"
    assert_selector ".selflink"
    sleep 1

    assert_equal 1, page.evaluate_script("window.__ring").uniq.length,
                 "the ring moved for a step that did not"
  end

  # Every frame's length of the ring's own arc.
  # The AID step slides in for 280ms, and a press aimed at Trio while the cards
  # are still travelling lands where Trio was a frame ago — no error, no
  # navigation, a screenshot of the same step (`settle_motion`). Several tests
  # in this file failed that way on a busy machine, so the wait lives here.
  def pick_trio
    assert_selector "h1", text: "Which AID app do you use right now?"
    settle_motion
    find(".choice", text: "Trio").click
    assert_selector "h1", text: "Connect Trio."
  end

  # Every frame of the ring, except the frames that are not this ring.
  #
  # Turbo paints a cached snapshot of the page it is going to while it fetches
  # the real one, and the whole suite shares one browser — so a step an earlier
  # test walked through has a snapshot, and that snapshot holds the ring at the
  # value it finished on. Sampling it reads the destination before the step
  # that travels there has begun, which is a bounce in the numbers and nothing
  # on the screen. `data-turbo-preview` is Turbo's own word for "this is not
  # the live page yet", so those frames are skipped rather than measured. A
  # laptop swaps the preview out before the first frame and never saw it; a
  # runner at half the speed holds it for several.
  def watch_the_ring
    page.execute_script(<<~JS)
      window.__ring = []
      const start = performance.now()
      const tick = () => {
        const preview = document.documentElement.hasAttribute("data-turbo-preview")
        const arc = document.querySelector(".berry-ring circle[stroke-dasharray]")
        if (arc && !preview) window.__ring.push(Math.round(parseFloat(getComputedStyle(arc).strokeDasharray)))
        if (performance.now() - start < 1200) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    JS
  end

  # The way to hand the credentials to another device sits in the top right,
  # beside the Address label and flush with the field's own right edge. At the
  # foot of the card it stood next to the footer's "I already use Nightscout"
  # and the two read as a pair of alternatives (user report: "it fights with the
  # nightscout link"), which they are not: one is another way to do this step,
  # the other leaves it.
  test "the other-device link sits in the corner, not beside the Nightscout one" do
    visit onboarding_path(step: "treatment")
    click_on "A looping app runs my insulin"
    pick_trio

    where = page.evaluate_script(<<~JS)
      (() => {
        const label = document.querySelector(".connect-field__label").getBoundingClientRect()
        const field = document.querySelector(".connect-field__box").getBoundingClientRect()
        const link = [ ...document.querySelectorAll("a.link-button") ]
          .find((a) => a.textContent.trim() === "Set it up from another device")
          .getBoundingClientRect()
        const foot = document.querySelector(".onboard__foot").getBoundingClientRect()
        return { onTheLabelsLine: Math.round(Math.abs(link.top - label.top)),
                 pastTheLabel: Math.round(link.left - label.right),
                 flushRight: Math.round(Math.abs(link.right - field.right)),
                 clearOfTheFooter: Math.round(foot.top - link.bottom) }
      })()
    JS

    assert_operator where["onTheLabelsLine"], :<=, 3, "it is not on the label's line"
    assert_operator where["pastTheLabel"], :>, 100, "it is not away to the right"
    assert_operator where["flushRight"], :<=, 2, "it does not line up with the field"
    assert_operator where["clearOfTheFooter"], :>, 100, "it is still down by the footer"
  end

  # A form with no fields is not a row of the step. Five steps answer with a
  # press rather than a field, and each carries one so Continue has something
  # to post; as an ordinary flex child it took the column's 26px gap on each
  # side of nothing (user report: "can you reduce the gap here?", then "here is too
  # big space still"). Where it sat in the middle that doubled the space under
  # the blurb; where it sat at the end it piled up above the footer instead.
  test "no step opens a gap around a form with nothing in it" do
    %w[nsq units target photo].each do |step|
      visit onboarding_path(step: step)
      assert_selector ".onboard__head"

      room = page.evaluate_script(<<~JS)
        (() => {
          const kids = [ ...document.querySelector(".onboard__step").children ]
          const drawn = kids.filter((c) => c.getBoundingClientRect().height > 0)
          const blurb = document.querySelector(".onboard__head").getBoundingClientRect()
          const foot = document.querySelector(".onboard__foot").getBoundingClientRect()
          return { under: Math.round(drawn[1].getBoundingClientRect().top - blurb.bottom),
                   over: Math.round(foot.top - drawn[drawn.length - 1].getBoundingClientRect().bottom) }
        })()
      JS

      assert_in_delta 26, room["under"], 3, "#{step}: under the blurb"
      assert_operator room["over"], :<=, 30, "#{step}: above the footer"
    end
  end

  # And the form it is all for still submits.
  test "Continue posts the step that has no fields" do
    visit onboarding_path(step: "treatment")
    click_on "A looping app runs my insulin"
    pick_trio

    click_on "Continue"

    assert_no_selector "h1", text: "Connect Trio."
  end
end
