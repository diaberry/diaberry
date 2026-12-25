require "application_system_test_case"

# The setup screen in a real browser (SPEC §8.1): the person's own Diary
# assembling itself. The server decides what is true of each day; these are the
# things only a browser can show — which day lands first, what a poll does to
# a day that has landed, what moves and what holds still, and how it ends.
#
# The server and the test share a process, so a progress line written to the
# cache here is what the next poll of the screen reads.
class SetupScreenTest < ApplicationSystemTestCase
  PROGRESS = Nightscout::Backfill::PROGRESS_KEY

  setup do
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/status.json})
      .to_return(body: '{"status":"ok"}', headers: { "Content-Type" => "application/json" })
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/})
      .to_return(body: "[]", headers: { "Content-Type" => "application/json" })
  end

  teardown { Current.reset }

  # ---- showing days -------------------------------------------------------

  test "the days land one at a time, newest first, and the rest keep breathing" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")

      assert_selector ".setup-tile[data-state=waiting]", count: 14
      assert_no_selector ".setup-tile.is-in"
      watch_days_land

      fill_days(0..6)
      progress(days: 7)

      assert_selector ".setup-tile.is-in", count: 7, wait: 12
      assert_equal landed.sort.reverse, landed, "newest first"
      assert_equal 7, landed.length
      assert_selector ".setup-tile[data-state=waiting]", count: 7
      assert_equal [ "setup-breathe" ], animation_names(".setup-tile[data-state=waiting]").uniq,
                   "what has not come yet breathes"
      sleep 1 # the last day is still fading in
      assert page.evaluate_script(<<~JS), "what has come is still"
        Array.from(document.querySelectorAll(".setup-tile.is-in")).every((el) => el.getAnimations().length === 0)
      JS
    end
  end

  test "a poll does not replay a day that has landed, or restart the dots" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")

      fill_days(0..2)
      progress(days: 3)
      assert_selector ".setup-tile.is-in", count: 3, wait: 12
      sleep 1 # the landing itself is 0.7s of fade

      page.execute_script(<<~JS)
        window.__day = document.querySelector(".setup-tile.is-in")
        window.__dots = document.querySelector(".setup__dots i")
        window.__title = document.querySelector(".setup__title")
        window.__replays = []
        window.__reloads = 0
        document.addEventListener("turbo:frame-render", () => {
          window.__reloads += 1
          // Two frames on: by then a restarted animation would be running.
          requestAnimationFrame(() => requestAnimationFrame(() => {
            window.__replays.push(window.__day.getAnimations().some((a) => a.animationName === "setup-land"))
          }))
        })
      JS
      wait_for_polls 1
      # The answer is written two frames after the poll is counted.
      Timeout.timeout(5) { sleep 0.05 until page.evaluate_script("window.__replays.length") >= 1 }

      assert page.evaluate_script("document.querySelector('.setup-tile.is-in') === window.__day"),
             "the day is the same node"
      assert page.evaluate_script("document.querySelector('.setup__dots i') === window.__dots")
      assert page.evaluate_script("document.querySelector('.setup__title') === window.__title"),
             "the title has not changed, so it is the node that was there"
      assert_equal [ false ], page.evaluate_script("window.__replays").uniq, "a landed day does not land again"
      assert page.evaluate_script("window.__day.classList.contains('is-in')"), "the morph kept the day shown"
      assert page.evaluate_script(<<~JS), "the dots went on where they were"
        window.__dots.getAnimations().some((a) => a.animationName === "setup-dot" && a.currentTime > 3500)
      JS
    end
  end

  # ---- holding still -------------------------------------------------------

  test "when nothing is moving, nothing on the screen moves" do
    with_virtual_authenticator do
      onboard_in_browser

      assert_selector ".setup[data-setup-pulse=true] .setup-tile[data-state=waiting]"
      assert_equal "setup-breathe", animation_names(".setup-tile[data-state=waiting]").first

      User.sole_user.update!(created_at: 20.minutes.ago)

      assert_selector ".setup[data-setup-stalled=true][data-setup-pulse=false]", wait: 12
      assert_text "Trio has not sent us anything yet."
      assert_equal [ "none" ], animation_names(".setup-tile[data-state=waiting]").uniq
      assert_no_selector ".setup__dots", visible: :all
      assert_selector ".setup__foot a, .setup__foot button", text: "I turned it on"
    end
  end

  # The walk could not get an answer and has a try queued (SPEC §5.4). Nothing
  # has given up, so the screen does not say it could not reach Nightscout; and
  # nothing is moving, so nothing on it moves.
  test "a walk waiting to try again stands still, says so, and offers the door" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")
      assert_selector ".setup__grid", visible: :all

      Rails.cache.write(PROGRESS, { state: "waiting", days: 0, target: 14, error: "Nightscout answered 502.",
                                    resume_at: 5.minutes.from_now, updated_at: Time.current })

      assert_selector ".setup[data-setup-state=import-paused][data-setup-stalled=true][data-setup-pulse=false]", wait: 12
      assert_selector ".setup__title", text: "Your Nightscout is not answering."
      assert_selector ".setup__sub", text: "Diaberry will try again on its own. Go in now and your history will appear as it lands."
      assert_no_text "could not reach"
      assert_equal [ "none" ], animation_names(".setup-tile[data-state=waiting]").uniq
      assert_no_selector ".setup__dots", visible: :all
      assert_selector ".setup__foot a, .setup__foot button", text: "Enter Diaberry", count: 1
      assert_selector ".setup__foot button", text: "Try now", count: 1
      assert_current_path onboarding_path, ignore_query: true
    end
  end

  # Turbo marks a frame busy while it reloads, and the app dims a busy frame so
  # that a tap is seen to have been heard (`turbo-frame[aria-busy]`). This frame
  # reloads itself every three seconds with nobody having tapped anything, so on
  # a server that answers slowly the whole calendar would step back and forth
  # forever. A localhost answer is faster than a frame and hides it, so the
  # answer is held for a third of a second here, the way a small server's is.
  test "a slow poll does not dim the screen" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")
      assert_selector ".setup__grid", visible: :all

      page.execute_script(<<~JS)
        const frame = document.querySelector("#setup-progress")
        const fetched = window.fetch.bind(window)
        window.fetch = (...args) => new Promise((done) => setTimeout(() => done(fetched(...args)), 300))
        window.__busy = 0
        window.__dimmest = 1
        new MutationObserver(() => {
          if (frame.getAttribute("aria-busy") === "true") window.__busy += 1
        }).observe(frame, { attributes: true, attributeFilter: [ "aria-busy" ] })
        const look = () => {
          window.__dimmest = Math.min(window.__dimmest, parseFloat(getComputedStyle(frame).opacity))
          requestAnimationFrame(look)
        }
        look()
      JS

      Timeout.timeout(15) { sleep 0.2 until page.evaluate_script("window.__busy") >= 2 }
      assert_equal 1, page.evaluate_script("window.__dimmest"), "two slow polls, and the screen never stepped back"
    end
  end

  # Two things to choose between, so neither is the footnote: the way on and the
  # way past are the same height and the same size of type.
  test "the two buttons under a stalled screen are the same size" do
    with_virtual_authenticator do
      onboard_in_browser
      assert_selector ".setup__grid", visible: :all # the account exists once the screen does
      User.sole_user.update!(created_at: 20.minutes.ago)
      assert_selector ".setup__foot .pill", count: 2, wait: 12

      boxes = page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll(".setup__foot .pill")).map((el) => {
          const box = el.getBoundingClientRect()
          return { height: Math.round(box.height), top: Math.round(box.top), font: getComputedStyle(el).fontSize }
        })
      JS
      assert_equal 1, boxes.map { it["height"] }.uniq.length, boxes.inspect
      assert_equal 1, boxes.map { it["top"] }.uniq.length, "side by side, on one line"
      assert_equal 1, boxes.map { it["font"] }.uniq.length, boxes.inspect
    end
  end

  # ---- every width ---------------------------------------------------------
  #
  # The honest 320, 360 and 390 are in the screenshots: Chrome will not make a
  # window narrower than about 500px on macOS (see `resize_to`), so PHONE here is
  # a 500px viewport locally and a real 390 in CI. What these hold is the rule
  # either way: nothing scrolls sideways and nothing leaves its tile.

  test "on a tablet nothing scrolls sideways, every day's words are inside their tile, and the notes show" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")
      resize_to TABLET
      fill_days(0..6)
      progress(days: 7)
      assert_selector ".setup-tile.is-in", count: 7, wait: 12

      assert_fits
      notes = page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll(".setup-tile__pct small")).map((el) => getComputedStyle(el).display)
      JS
      assert_not_includes notes, "none", "there is room for 'so far' and 'now' above 660px"
    end
  end

  # 600 is between the two: wider than a phone, narrower than the 650px a column
  # needs to hold "58% so far". The notes once stayed from 560px up and spilled
  # out of the first tile for the next hundred pixels.
  test "on a phone, and a window just wider than one, nothing scrolls sideways or leaves its tile, and the notes give way" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")
      fill_days(0..6)
      progress(days: 7)
      assert_selector ".setup-tile.is-in", count: 7, wait: 12

      [ PHONE, [ 600, 900 ] ].each do |size|
        resize_to size
        assert_fits
        notes = page.evaluate_script(<<~JS)
          Array.from(document.querySelectorAll(".setup-tile__pct small")).map((el) => getComputedStyle(el).display)
        JS
        assert_equal [], notes - [ "none" ], "'so far' and 'now' do not fit a column at #{size.first}px"
      end
    end
  end

  test "on a phone held sideways the page scrolls and the way past can still be reached" do
    with_virtual_authenticator do
      onboard_in_browser
      assert_selector ".setup__grid", visible: :all # the account exists once the screen does
      resize_to PHONE_SIDEWAYS
      User.sole_user.update!(created_at: 20.minutes.ago)
      assert_selector ".setup__foot .pill", count: 2, wait: 12

      assert_fits
      assert page.evaluate_script("document.documentElement.scrollHeight > window.innerHeight"),
             "the card is taller than a sideways phone, so the page has to scroll"
      click_on "Set this up later" # Capybara scrolls to it; nothing clips it
      assert_current_path root_path
    end
  end

  # ---- the ending ----------------------------------------------------------

  test "when every day is in, the berry celebrates, the words change, and the Diary opens" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")
      assert_selector ".setup-tile[data-state=waiting]", count: 14

      fill_days(0..13)
      progress(days: 14)

      assert_selector ".berry-mark--setup.is-celebrating", wait: 20
      assert_selector ".setup__title", text: "Your Diaberry is ready."
      assert_selector ".setup-tile.is-in", count: 14 # every day had landed before the berry
      assert_equal 2, title_lines, "said alone, the ending is two short lines"
      assert_no_selector ".setup__dots"
      assert_no_selector ".setup-tile[data-state=waiting]"

      assert_current_path root_path, wait: 10
      assert_not_nil User.sole_user.setup_finished_at
    end
  end

  test "an ending with a sentence under it keeps its title on one line" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")
      fill_days(0..13)
      progress(days: 14, target: 90)

      assert_selector ".berry-mark--setup.is-celebrating", wait: 20
      assert_selector ".setup__title", text: "Your Diaberry is ready."
      assert_selector ".setup__sub", text: "Your older months keep arriving behind you."
      assert_equal 1, title_lines
    end
  end

  test "the door is never opened before the last day has landed" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")
      fill_days(0..13)
      progress(days: 14)

      page.execute_script(<<~JS)
        window.__order = []
        new MutationObserver(() => {
          const landed = document.querySelectorAll(".setup-tile.is-in").length
          const ready = document.querySelector(".setup__title")?.textContent.includes("is ready")
          if (ready && landed < 14) window.__order.push("ready before " + landed)
        }).observe(document.querySelector(".onboard__inner"), { subtree: true, childList: true, characterData: true, attributes: true })
      JS
      assert_selector ".setup__title", text: "Your Diaberry is ready.", wait: 20
      assert_equal [], page.evaluate_script("window.__order")
    end
  end

  test "a tab nobody is looking at goes straight in" do
    with_virtual_authenticator do
      onboard_in_browser(nightscout: "mia-cgm.example.com")
      fill_days(0..13)
      page.execute_script("Object.defineProperty(document, 'hidden', { get: () => true })")
      progress(days: 14)

      assert_current_path root_path, wait: 10
      assert_not_nil User.sole_user.setup_finished_at
    end
  end

  test "a Trio whose first reading arrives says what it will do, then goes in" do
    with_virtual_authenticator do
      onboard_in_browser
      assert_text "Still waiting on Trio."

      user = User.sole_user
      UploadCredential.sole.saw_upload!(device: "Trio")
      Current.user = user
      fill_days(0..0)

      assert_selector ".setup__title", text: "Your Diaberry is ready.", wait: 20
      assert_selector ".setup__sub", text: "It fills from Trio as the day goes."
      assert_current_path root_path, wait: 10
    end
  end

  private

  # A day with readings the way the Diary reads one. `offsets` count back from
  # today.
  def fill_days(offsets)
    assert_selector ".setup__grid", visible: :all # the account exists once the screen does
    user = User.sole_user
    Current.user = user
    today = Current.today

    offsets.each do |offset|
      day = today - offset
      midnight = day.in_time_zone(user.timezone)
      readings = (0...30).map do |i|
        { measured_at: midnight + (i * 20).minutes, value_mgdl: 100 + (i * 7 % 60), source_uid: "setup-#{day}-#{i}", day: day }
      end
      GlucoseReading.import(readings.select { it[:measured_at] < Time.current })
      DayStat.recompute(day, user: user)
    end
  end

  def progress(days:, target: 14, state: "running")
    Rails.cache.write(PROGRESS, { state: state, days: days, target: target, updated_at: Time.current })
  end

  # Records the order the days gain `is-in`, whatever the morph does around it.
  def watch_days_land
    page.execute_script(<<~JS)
      window.__landed = []
      new MutationObserver((records) => records.forEach((record) => {
        const tile = record.target
        if (tile.classList?.contains("is-in") && !window.__landed.includes(tile.dataset.day)) {
          window.__landed.push(tile.dataset.day)
        }
      })).observe(document.querySelector("#setup-progress"), { subtree: true, attributes: true, attributeFilter: [ "class" ] })
    JS
  end

  def landed = page.evaluate_script("window.__landed")

  # No sideways scroll, and the text of every date and percentage inside the
  # tile that holds it.
  def assert_fits
    fit = page.evaluate_script(<<~JS)
      (() => {
        const range = (el) => { const r = document.createRange(); r.selectNodeContents(el); return r.getBoundingClientRect() }
        const offenders = []
        document.querySelectorAll(".setup-tile[data-day]").forEach((tile) => {
          const box = tile.getBoundingClientRect()
          tile.querySelectorAll(".setup-tile__date, .setup-tile__pct").forEach((el) => {
            if (getComputedStyle(el).display === "none" || !el.textContent.trim()) return
            const text = range(el)
            if (text.left < box.left + 1 || text.right > box.right - 1) offenders.push(`${tile.dataset.day} "${el.textContent.trim()}"`)
          })
        })
        return { sideways: document.documentElement.scrollWidth - window.innerWidth, offenders }
      })()
    JS
    assert_operator fit["sideways"], :<=, 0, "the page scrolls sideways"
    assert_equal [], fit["offenders"], "words outside their tile"
  end

  def title_lines
    page.evaluate_script(<<~JS)
      (() => {
        const title = document.querySelector(".setup__title")
        return Math.round(title.getBoundingClientRect().height / parseFloat(getComputedStyle(title).lineHeight))
      })()
    JS
  end

  def animation_names(selector)
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll(#{selector.to_json})).map((el) => getComputedStyle(el).animationName)
    JS
  end

  def wait_for_polls(count)
    Timeout.timeout(15) { sleep 0.2 until page.evaluate_script("window.__reloads") >= count }
  end
end
