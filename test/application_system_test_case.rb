require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  # The layout's two behaviour switches sit at 700px and 860px, so the
  # default window is a desktop and phone tests resize explicitly (SPEC §7.2).
  DESKTOP = [ 1440, 1000 ].freeze
  TABLET  = [ 768, 1000 ].freeze
  PHONE   = [ 390, 844 ].freeze
  # The same phone on its side. The window is taller than the 420 asked for once
  # Chrome's own chrome is deducted, so tests here assert what a short viewport
  # does rather than where a particular pixel lands.
  PHONE_SIDEWAYS = [ 844, 420 ].freeze

  # WebAuthn binds credentials to an origin, and an RP ID has to be a domain
  # name — so the test server answers on localhost at a fixed port.
  Capybara.server_host = "localhost"
  Capybara.server_port = 43_117
  Capybara.app_host = "http://localhost:#{Capybara.server_port}"

  # One process, because the port above is fixed. Parallel workers would all
  # try to bind it, and the ones that failed would talk to another worker's
  # server — which is another worker's database.
  parallelize(workers: 1)

  driven_by :selenium, using: :headless_chrome, screen_size: DESKTOP do |options|
    options.add_argument("--force-device-scale-factor=1")
    options.add_argument("--hide-scrollbars")
    # Headless Chrome on a CI box has no mouse to report, so it answers
    # `(hover: hover) and (pointer: fine)` with no, and every control the
    # stylesheet hides until it is pointed at is shown all the time, as it is
    # on a touch screen. A Mac reports a mouse. Say so here: 4 is a fine
    # pointer, 2 can hover.
    options.add_argument("--blink-settings=primaryPointerType=4,availablePointerTypes=4,primaryHoverType=2,availableHoverTypes=2")
  end

  setup do
    WebAuthn.configuration.allowed_origins = [ Capybara.app_host ]
    # The browser is shared across tests, so a test that resized to a phone
    # would otherwise hand the next one a 390px window.
    resize_to DESKTOP
  end

  # Chrome's virtual authenticator: a real WebAuthn ceremony with no hardware.
  def with_virtual_authenticator
    authenticator = page.driver.browser.add_virtual_authenticator(
      ::Selenium::WebDriver::VirtualAuthenticatorOptions.new(
        protocol: :ctap2,
        transport: :internal,
        resident_key: true,
        user_verification: true,
        user_verified: true
      )
    )
    yield authenticator
  ensure
    authenticator&.remove!
  end

  # The recovery link is the only sign-in that needs no authenticator. Minted
  # the way the server mints it, so these tests walk the real single-use path
  # instead of a hand-rolled token beside it (SPEC §6.1).
  #
  # The onboarding tour's popup sits in the corner of every screen of an account
  # that has finished setup and not been through it (SPEC §8.13), over the
  # bottom of the right rail and ahead of the install banner and the time zone
  # card. A test about something else says the tour is over, rather than
  # clicking a card away it never wanted; the one about the tour passes
  # `tour: :pending` and sees what a new account sees.
  def sign_in_through_recovery(user = @user, tour: :over)
    user.update_columns(tour_finished_at: Time.current) if tour == :over && user.tour_finished_at.nil?
    visit "/recovery/#{Recovery.mint(user)}"
  end

  # A .berry locked the way the download locks it (SPEC §8.12.7), written to
  # `path`: by the real age, so a test that needs one skips where there is none.
  def write_locked_berry(path, lines, password)
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?

    File.open(path, "wb") { |file| Berry::Lock.seal(password, to: file) { it.write(berry_source(lines).string) } }
  end

  # The install prompt is a fixed card in the bottom-left corner of every data
  # screen, and on a 1440x1000 window it lands over the bolus chart (SPEC §7.5).
  # Both of its surfaces go for good once a phone has signed in, so a test about
  # something else says that rather than clicking a card away it never wanted —
  # and it exercises the real kill switch while it is there.
  #
  # Through `Device.open!` with an iPhone's user agent, so `DeviceName` names the
  # row the way a real sign-in would. This used to enrol a second passkey, which
  # was the old kill switch and is not one any more: a synced keychain signs a
  # phone in without ever creating a second passkey (SPEC §7.5).
  IPHONE_AGENT = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) " \
                 "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

  def already_on_a_phone(user = @user)
    Device.open!(user: user, request: ActionDispatch::Request.new(
      "HTTP_USER_AGENT" => IPHONE_AGENT, "REMOTE_ADDR" => "127.0.0.1"
    ))
  end

  def add_a_passkey(user, nickname)
    challenge = WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge
    raw = WebAuthn::FakeClient.new(Capybara.app_host).create(challenge: challenge)
    credential = WebAuthn::Credential.from_create(raw)

    user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                          sign_count: credential.sign_count, nickname: nickname)
  end

  # Turbo replaces the whole document on a form submit, and Chrome answers a
  # read of a node from the document it just left with "Node with given id does
  # not belong to the document" — an UnknownError, not the stale reference
  # Capybara knows to retry, so the retry never happens and the test errors.
  # Anything that resolves a node and then reads or presses it can land in that
  # window: the assertion after a click races the render the click asked for.
  # Running the whole block again resolves against the new document.
  #
  # Deliberately here rather than in the driver: adding UnknownError to
  # Capybara's invalid_element_errors would swallow every genuine one for the
  # full wait time, and this is the one race worth being patient about.
  def despite_a_document_swap(tries: 8)
    attempts = 0
    begin
      yield
    rescue Selenium::WebDriver::Error::StaleElementReferenceError,
           Selenium::WebDriver::Error::UnknownError
      # A busy machine running the whole suite can go stale twice in a row.
      raise if (attempts += 1) >= tries
      sleep 0.25
      retry
    end
  end

  # Every frame's height of a panel that is opening or shutting. Five things on
  # the app grow into place and collapse on the way out (SPEC §7.3), and a test
  # about one of them has to say what happened on the way rather than where it
  # ended up: an animation that never ran ends up in exactly the right place.
  def watch_height(selector, for_ms: 1200)
    page.execute_script(<<~JS)
      window.__seen = []
      const start = performance.now()
      const tick = () => {
        const box = document.querySelector(#{selector.to_json})
        window.__seen.push(box ? Math.round(box.getBoundingClientRect().height) : -1)
        if (performance.now() - start < #{for_ms}) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    JS
  end

  # Every frame's angle of a caret that is turning over, read off the composed
  # matrix rather than the style, so a CSS rotation and a scripted one answer
  # the same way.
  def watch_angle(selector, for_ms: 900)
    page.execute_script(<<~JS)
      window.__deg = []
      const start = performance.now()
      const tick = () => {
        const caret = document.querySelector(#{selector.to_json})
        if (caret) {
          const m = new DOMMatrix(getComputedStyle(caret).transform)
          window.__deg.push(Math.round(Math.atan2(m.b, m.a) * 180 / Math.PI))
        }
        if (performance.now() - start < #{for_ms}) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    JS
  end

  # A caret that jumps is drawn at 0 and at 180 and nowhere else.
  def turned_through_the_middle(complaint)
    seen = page.evaluate_script("window.__deg")
    between = seen.count { it.between?(5, 175) }
    assert_operator between, :>=, 3, "#{complaint}: #{seen.uniq.inspect}"
  end

  # Both directions are the same assertion: the panel was drawn at heights that
  # are neither nothing nor all of it.
  #
  # A share of the panel rather than a number of pixels — these run from a 36px
  # run's answer to a 1,476px Therapy section — and a *narrow* margin either
  # end, 3%, because the curve is an ease-out and spends most of its frames
  # near the top. A 15% band read a perfectly clean travel
  # (0 → 69 → 124 → 161 → 185 → 200 → 209 → 214 → 216) as only three samples,
  # which fails on a loaded machine that had nine frames to give.
  def grew_through_the_middle(complaint, minimum: 40)
    seen = page.evaluate_script("window.__seen").reject { it.negative? }
    full = seen.max
    assert_operator full, :>, minimum, "nothing was measured"

    between = seen.count { it.between?(full * 0.03, full * 0.97) }
    assert_operator between, :>=, 3, "#{complaint}: #{seen.uniq.sort.inspect}"
  end

  # Waits until nothing on the page is moving: no animation running, and the
  # scroll position the same twice in a row.
  #
  # Selenium works out where to click and then clicks there. Anything still in
  # motion in between takes the target out from under the press, and the press
  # lands on nothing — no error, no navigation, just a page that did not do what
  # the test asked, and a screenshot of the page it was already on. It shows up
  # under load, where an animation that is over in 280ms on an idle machine is
  # not over when the rest of the suite is running beside it.
  def settle_motion(within: 2)
    deadline = Time.current + within
    was = nil

    loop do
      moving, here = page.evaluate_script(<<~JS)
        [ document.getAnimations().some((a) => a.playState === "running"),
          Math.round(window.scrollY) ]
      JS
      break if (!moving && here == was) || Time.current > deadline

      was = here
      sleep 0.05
    end
  end

  # Capybara's own `hover` goes to the middle of an element and takes no
  # arguments; reading a curve needs a particular point on it. Offsets are from
  # the centre, the way Selenium measures them.
  def hover_offset(selector, x:, y: 0)
    element = find(selector)
    page.driver.browser.action.move_to(element.native, x, y).perform
  end

  # A pointer at a minute of the day on the phone's glucose plot (SPEC §8.3.7).
  # The plot is as many minutes wide as the window the page says it drew, and a
  # mouse reads the day by hovering, so this is what a finger over it does.
  def hover_phone_at(minute)
    window = find(".day-phone", visible: :all)["data-day-phone-window-value"].to_i
    plot = find(".phone-plot--glucose")
    width = plot.native.rect.width
    x = [ (minute.to_f / window * width).round, width.floor - 1 ].min
    page.driver.browser.action.move_to(plot.native, x - width / 2, 0).perform
  end

  # No two labels on the phone's time axis may touch (SPEC §8.3.7): on a 24-hour
  # clock "00:00" and "03:00" are 34px each, and a day 30 hours long puts a
  # label every 30px.
  def assert_axis_labels_apart
    boxes = page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".phone-axis__label")].map((el) => {
        const box = el.getBoundingClientRect()
        return [ box.left, box.right ]
      })
    JS
    assert_operator boxes.length, :>=, 2
    boxes.each_cons(2) { |left, right| assert_operator left[1], :<, right[0], "axis labels touch: #{boxes}" }
  end

  def forget_this_browser
    page.driver.browser.manage.delete_all_cookies
  end

  # Note for anyone chasing a layout bug that only fails in CI: Chrome will not
  # make a window narrower than about 500px on macOS, so PHONE below is a 500px
  # viewport there and a real 390 on Linux. Driving the viewport directly with
  # Emulation.setDeviceMetricsOverride does fix that, and was tried — it also
  # made "Node with given id does not belong to the document" show up
  # intermittently across unrelated tests, which is a worse problem than the one
  # it solved. CI is the honest phone; check a failure there before assuming the
  # local pass means anything.
  def resize_to(size)
    page.driver.browser.manage.window.resize_to(*size)
  end

  # Walks the wizard the way a person would. `nightscout:` takes the Sidecar
  # path; without it the AID uploads to us and there is nothing to type.
  # `clock:` is the label of a clock button to press ("13:30"); without one the
  # guess from the machine's own timezone is left as it is.
  def onboard_in_browser(name: "Mia Molvik", nightscout: nil, clock: nil)
    visit onboarding_path
    click_on "Set up Diaberry"

    # the intro plays for a few seconds and then moves on by itself
    assert_selector "a", text: "Skip"
    click_on "Skip"

    # The gate: everything Diaberry does is read out of what a loop uploads.
    assert_selector "h1", text: "How do you take your insulin?"
    find(".choice", text: "A looping app runs my insulin").click

    assert_selector "h1", text: "Which AID app do you use right now?"
    if nightscout
      click_on "Give Diaberry a test drive first, via Nightscout"
      assert_selector "h1", text: "Where is your Nightscout?"
      fill_in "onboarding[nightscout_url]", with: nightscout
      fill_in "onboarding[nightscout_secret]", with: "secret"
      click_on "Continue"
    else
      find(".choice", text: "Trio").click
      assert_selector "h1", text: "Connect Trio."
      click_on "Continue"

      assert_selector "h1", text: "Have you used Nightscout before?"
      find(".choice", text: "No, this is my first time").click
      # "No" stays on the step and re-renders it, so Continue can be pressed
      # before the answer has landed and the wizard then does not move. Wait
      # for what that answer draws.
      assert_selector ".onboard__infobox-title", text: "Then we start from today."
      click_on "Continue"
    end

    assert_selector "h1", text: "What is your name?"
    fill_in "onboarding[name]", with: name
    click_on "Continue"

    assert_selector "h1", text: "Make Diaberry yours."
    click_on "Skip for now"

    # A date of birth is required: every report carries one.
    assert_selector "h1", text: "When were you born?"
    fill_in "onboarding[dob_day]", with: "14"
    fill_in "onboarding[dob_month]", with: "3"
    fill_in "onboarding[dob_year]", with: "2001"
    click_on "Continue"

    assert_selector "h1", text: "When were you diagnosed?"
    fill_in "onboarding[dx_day]", with: "12"
    fill_in "onboarding[dx_month]", with: "8"
    fill_in "onboarding[dx_year]", with: "2025"
    click_on "Continue"

    assert_selector "h1", text: "How do you read your sugar?"
    find("button.choice", text: "mmol/L").click
    assert_selector "button.choice[aria-pressed=true]", text: "mmol/L"
    if clock
      find("button.choice", text: clock).click
      assert_selector "button.choice[aria-pressed=true]", text: clock
    end
    click_on "Continue"

    assert_selector "h1", text: "What is your range?"
    click_on "Continue"

    assert_selector "h1", text: "One last thing: a way back in."
    click_on "Create account with a passkey"
  end
end
