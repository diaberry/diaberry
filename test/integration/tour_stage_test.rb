require "test_helper"

# The saved screens the tour plays on, and the policy they are served under
# (SPEC §6.2, §8.13).
class TourStageTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC", setup_finished_at: Time.utc(2026, 8, 21, 9))
    Current.user = @user
    sign_in_with_passkey
  end

  test "it needs a signed-in person" do
    stranger = open_session
    stranger.get tour_screen_path("diary")

    assert_equal new_session_url, stranger.response.location
  end

  test "a screen the tour does not have is not found" do
    get "/tour/screens/nowhere"

    assert_response :not_found
  end

  test "a screen is the saved copy for the units and clock the person reads in" do
    {
      [ "mmol", "24h" ] => "mmol_24h", [ "mmol", "12h" ] => "mmol_12h",
      [ "mgdl", "24h" ] => "mgdl_24h", [ "mgdl", "12h" ] => "mgdl_12h"
    }.each do |(units, clock), set|
      @user.update!(units: units, clock: clock)
      get tour_screen_path("diary")

      assert_response :success
      assert_equal Tour::Screens.file(set, "diary").read.strip, shell_of(response.body).strip,
                   "#{units} #{clock} should be given #{set}"
    end
  end

  test "the page is a bare stage: the saved screen under the app's styles and scripts, with Turbo off" do
    get tour_screen_path("diary")

    assert_select "body.tour-stage[data-turbo=false] div.shell", 1
    assert_select "link[rel=stylesheet]", 2
    assert_select "script[type=importmap]", 1
    # None of what the app wraps round a page of its own.
    assert_select "#tour", count: 0
    assert_select ".install-banner", count: 0
    assert_select ".tz-card", count: 0
    assert_select "[data-controller~=live-refresh]", count: 0
    assert_select "meta[name=turbo-visit-control][content=reload]", 1
  end

  test "it is the one page that may be framed, and the one that may do the least" do
    get tour_screen_path("diary")
    policy = response.headers["Content-Security-Policy"]

    assert_includes policy, "frame-ancestors 'self'"
    assert_includes policy, "form-action 'none'"
    assert_includes policy, "connect-src 'none'"
    assert_includes policy, "default-src 'none'"
    assert_includes policy, "script-src 'self'"
    assert_no_match(/unsafe-inline|unsafe-eval/, policy)
  end

  test "the rest of the app gained a permission to frame its own stage and nothing else" do
    get diary_path
    directives = directives_of(response.headers["Content-Security-Policy"])

    assert_equal [ "'self'" ], directives["frame-src"]
    assert_equal [ "'none'" ], directives["frame-ancestors"], "no page but the stage may be framed"
    assert_equal [ "'self'" ], directives["form-action"]
    assert_equal [ "'self'" ], directives["connect-src"]
    assert_equal %w[base-uri connect-src default-src font-src form-action frame-ancestors frame-src
                    img-src manifest-src object-src script-src style-src worker-src],
                 directives.keys.sort
  end

  test "every screen the tour names is served, the month included" do
    Tour::Screens::NAMES.each do |name|
      get tour_screen_path(name)

      assert_response :success, name
      assert_select "div.shell [data-tour]", minimum: 1
    end
    assert_includes Tour::Screens::NAMES, "diary_month"
  end

  test "a screen carries what the example copies, as markup the real page drew" do
    get tour_screen_path("diary")

    assert_select "template[data-tour-template=tag-block] .day-cell__tags .tag-chip", text: /__TOUR_TAG__/
    assert_select "template[data-tour-template=tag-block] .popover [data-tag-id]", minimum: 3
    assert_select "template[data-tour-template=period-month] [data-tour=save]", 1
    assert_select "template[data-tour-template=period-month] .chip[aria-pressed=true]", text: "1 month"

    get tour_screen_path("diary_month")

    assert_select "template[data-tour-template=tag-block]", 1
    assert_select "template[data-tour-template=period-month]", 0
  end

  test "the page the cursor plays on is told every screen's address, and the cursor has nothing to say for itself" do
    @user.update!(tour_finished_at: nil)
    travel_to Time.utc(2026, 8, 21, 12) do
      get diary_path
    end

    frame = css_select("#tour .tour-frame").first
    assert_equal Tour::Screens::NAMES.index_with { tour_screen_path(it, length: nil, start: nil) },
                 JSON.parse(frame["data-screens"])
    assert_select "#tour .tour-cursor[aria-hidden=true][hidden] .tour-cap:empty", 1
    assert_select "#tour .tour-cursor [style]", 0, "no style in the markup, the policy forbids it"

    # The words it shows are the step's, drawn into its card for the script to pick.
    says = JSON.parse(css_select("#tour .tour-step[data-key=diary]").first["data-says"])
    assert_equal %w[done hover month pen period pick save tap], says.keys.sort
    assert_equal I18n.t("tour.steps.diary.say.hover"), says["hover"]

    # The card's status lines, and the link that plays the step again: drawn
    # hidden, shown by the controller once the step has played.
    assert_select "#tour .tour-step[data-key=diary] .tour-step__watching", text: I18n.t("tour.step.watching")
    assert_select "#tour .tour-step[data-key=diary] .tour-step__watched", text: I18n.t("tour.step.watched")
    assert_select "#tour .tour-step[data-key=diary] .tour-step__head button.tour-step__replay[hidden][data-show=watched][data-action~='tour#replay']",
                  text: /\A\s*#{Regexp.escape(I18n.t("tour.step.replay"))}\s*\z/ do |replay|
      assert_equal I18n.t("tour.step.replay"), replay.first["aria-label"]
      assert_equal I18n.t("tour.step.replay"), replay.first["title"]
    end
  end

  test "a step says where a press may lead: step 1 lets nothing open, step 2 opens the one day there is" do
    @user.update!(tour_finished_at: nil)
    travel_to Time.utc(2026, 8, 21, 12) do
      get diary_path
    end

    first_step = css_select("#tour .tour-step[data-key=diary]").first
    assert_nil first_step["data-hops"]

    second = css_select("#tour .tour-step[data-key=day]").first
    assert_equal tour_screen_path("diary", length: nil, start: nil), second["data-src"], "it starts on the Diary and opens the day"
    assert_equal({ "day-open" => "day", "back" => "diary" }, JSON.parse(second["data-hops"]))

    says = JSON.parse(second["data-says"])
    assert_equal %w[board low open target], says.keys.sort
    assert_includes says["low"], "%{time}", "the label is filled in from the day's own readout"
  end

  test "Patterns carries the new run's row and the line above the card, as the app drew them" do
    Tour::Screens::NAMES.grep(/\Apatterns/).each do |name|
      get tour_screen_path(name)

      assert_select "template[data-tour-template=experiment-row] .experiment__text", text: "__TOUR_TEXT__", message: name
      assert_select "template[data-tour-template=experiment-row] .experiment__badge", text: "Experiment running"
      assert_select "template[data-tour-template=experiment-row] .experiment__row[data-tour=exp-row]", 1
      assert_select "template[data-tour-template=experiment-row] [data-accordion-key=experiment-new][hidden]", 1
      assert_select "template[data-tour-template=experiment-line] .experiment-line__text", text: /Experiment started/
      # What the page already has to open the card with and put it away again.
      assert_select ".exp-slim [data-tour=try][data-action='create-card#open']", 1
      assert_select "[data-create-card-target=card] [data-tour=exp-input]", 1
      assert_select "[data-create-card-target=card] [data-tour=exp-cancel]", 1
    end
  end

  test "the card's warning does not say three runs are going over a list that shows one" do
    get tour_screen_path("patterns")

    assert_select ".exp-form__warning", 0
    assert_select "#experiments .experiment__badge", count: 2
  end

  test "step 3 starts on Patterns and lets a claim open, the stress days hide and come back" do
    @user.update!(tour_finished_at: nil)
    travel_to Time.utc(2026, 8, 21, 12) do
      get diary_path
    end

    step = css_select("#tour .tour-step[data-key=patterns]").first
    assert_equal tour_screen_path("patterns", length: nil, start: nil), step["data-src"]
    assert_equal({ "pattern-open" => "patterns_open", "pattern-shut" => "patterns",
                   "hide-stress" => "patterns_hide_stress", "show-stress" => "patterns" },
                 JSON.parse(step["data-hops"]))

    says = JSON.parse(step["data-says"])
    assert_equal %w[after exercise finished hide open panel part start stress top try typed write], says.keys.sort
    assert_equal "Dinner an hour earlier", says["typed"]
    %w[part stress exercise after].each { assert_match(/%\{\w+\}/, says.fetch(it), "#{it} is filled in from the screen") }
  end

  test "step 4 starts on Therapy and lets Devices and one row open, and says what it writes" do
    @user.update!(tour_finished_at: nil)
    travel_to Time.utc(2026, 8, 21, 12) do
      get diary_path
    end

    step = css_select("#tour .tour-step[data-key=therapy]").first
    assert_equal tour_screen_path("therapy", length: nil, start: nil), step["data-src"]
    assert_equal({ "section-open" => "therapy_devices", "section-shut" => "therapy",
                   "row-open" => "therapy_row", "cancel" => "therapy_devices" },
                 JSON.parse(step["data-hops"]))
    assert_equal %w[copy devices row save timeline typed why], JSON.parse(step["data-says"]).keys.sort
  end

  test "the screen that follows the save shows the reason the cursor types, first on the timeline" do
    get tour_screen_path("therapy_saved")

    assert_select ".th-log .th-day:first-child [data-tour=entry-first] .th-entry__name", text: "Smooth Glucose Value"
    assert_select "[data-tour=entry-first] .th-entry__why", text: I18n.t("tour.steps.therapy.say.typed")
  end

  test "a sheet that would load its own calendar is given it, and told to wait for nothing" do
    get tour_screen_path("therapy_row")

    assert_select "turbo-frame#therapy-calendar:not([src]) .th-cal__month", text: /August 2026/
    assert_select "[data-tour=switch]", 1
    assert_select "button[data-tour=record]", text: "Save without monitoring"
  end

  test "the Therapy step says one more thing until the sheet is started" do
    @user.update!(tour_finished_at: nil, aid_app: "trio")
    get diary_path
    assert_select "#tour .tour-step[data-key=therapy] .tour-card__text", text: /#{Regexp.escape(I18n.t("tour.steps.therapy.text_start").strip)}/
    assert_equal 0, Therapy::Sheet.where(aid_app: "trio").count, "drawing the tour makes no sheet"

    Therapy::Sheet.current.update!(started_on: Date.new(2026, 8, 1))
    get diary_path
    assert_select "#tour .tour-step[data-key=therapy] .tour-card__text", text: I18n.t("tour.steps.therapy.text")
  end

  test "the appointment desk starts with no question and the visits before it, and carries the lists it will swap in" do
    get tour_screen_path("appointments")

    # The first #questions is the page's own; the others sit in the templates.
    assert_empty css_select("#questions").first.css(".ask-row")
    assert_select ".last-time .meta", text: /Saved 15 Jul 2026/
    assert_select ".archive-row", 2
    assert_select "[data-tour=ask-input]", 3, "the field, and a copy of it in each list the example swaps in"
    assert_select "template[data-tour-template=questions-added] .ask-row:not(.ask-row--done) .ask-row__text span", text: "__TOUR_TEXT__"
    assert_select "template[data-tour-template=questions-added] [data-tour=ask-check]", 1
    assert_select "template[data-tour-template=questions-asked] .ask-row.ask-row--done [data-tour=ask-check]", 1
    assert_select "template[data-tour-template=questions-asked] .ask-row--done .ask-row__text span", text: "__TOUR_TEXT__"
    assert_select "textarea[data-tour=said-input]", 1
    assert_select "[data-tour=keep]", 1
    assert_select "[data-tour=test]", text: "Test what they told me"
  end

  test "the kept visit says what the cursor writes, as the last time, with the visits before it in the archive" do
    get tour_screen_path("appointments_kept")

    assert_select ".last-time .meta", text: /Saved 19 Aug 2026/
    assert_select "[data-tour=kept-said]", text: I18n.t("tour.steps.appointments.say.typed_said")
    assert_select "[data-tour=kept-question]", text: I18n.t("tour.steps.appointments.say.typed_question")
    assert_select ".archive-row", 3
    assert_empty css_select("#questions").first.css(".ask-row"), "the list is empty again"
  end

  test "step 5 starts on the desk and has nowhere to go but the keep, which is the example's own" do
    @user.update!(tour_finished_at: nil)
    travel_to Time.utc(2026, 8, 21, 12) do
      get diary_path
    end

    step = css_select("#tour .tour-step[data-key=appointments]").first
    assert_equal tour_screen_path("appointments", length: nil, start: nil), step["data-src"]
    assert_nil step["data-hops"]
    assert_equal %w[add archive ask keep said test tick typed_question typed_said], JSON.parse(step["data-says"]).keys.sort
  end

  test "the reports builder starts on the clinic preset with the three reports made before it" do
    get tour_screen_path("reports")

    assert_select ".preset--on .preset__title", text: "For my clinic"
    assert_select "[data-tour=preset]", 1
    assert_select "[data-tour=details-open]", text: /Select what is included/
    assert_select "input[data-tour=make][value='Make report']", 1
    assert_select "#report_builder .archive-row[data-tour=made]", 3
    assert_select ".archive-row__date", text: "Clinic visit summary", count: 2
    assert_select ".archive-row__date", text: "My full record", count: 1
  end

  test "the builder with its parts showing, and with the Diary on, are the app's own answers to the two presses" do
    get tour_screen_path("reports_open")
    assert_select "[data-accordion-key=sections]:not([hidden])", 1
    assert_select "[data-tour=details-shut]", text: /Hide what is included/
    assert_select "a.toggle[data-tour=diary-on][aria-label='Include Diary']", 1
    assert_select ".preset--on", 1

    get tour_screen_path("reports_diary")
    assert_select "a.toggle--on[data-tour=diary-off][aria-label='Leave out Diary']", 1
    assert_select ".preset--on", 0, "a clinic summary with the Diary added is no longer the clinic preset"
    assert_select "input[data-tour=make]", 1
  end

  test "the report is the clinic's parts with the Diary, and carries the question that was waiting" do
    get tour_screen_path("report")

    assert_select ".report__head [data-tour=back]", 1
    assert_select ".report__head [data-tour=pdf]", text: "Save as PDF"
    assert_select ".report__head [data-tour=print]", text: "Print"
    assert_select ".report__body", text: /Daily glucose profiles/
    assert_select ".report__body", text: /Is my overnight basal right\?/
    assert_select ".report__body", text: /Ambulatory glucose profile/
  end

  test "the builder after has the new report first, then the three before" do
    get tour_screen_path("reports_made")

    assert_select "#report_builder .archive-row[data-tour=made]", 4
    first = css_select("#report_builder .archive-row").first
    assert_includes first.text, "My details, Glucose profile, Diary, Patterns, and My questions"
    assert_includes first.text, "made 19 Aug 2026"
    assert_includes css_select("#report_builder .archive-row").last.text, "made 3 Jun 2026"
  end

  test "step 6 starts on the builder, and may open and close its parts and switch the Diary" do
    @user.update!(tour_finished_at: nil)
    travel_to Time.utc(2026, 8, 21, 12) do
      get diary_path
    end

    step = css_select("#tour .tour-step[data-key=reports]").first
    assert_equal tour_screen_path("reports", length: nil, start: nil), step["data-src"]
    assert_equal({ "details-open" => "reports_open", "details-shut" => "reports", "diary-on" => "reports_diary",
                   "diary-off" => "reports_open", "back" => "reports_made" }, JSON.parse(step["data-hops"]))
    assert_equal %w[back detail diary kept make point ready], JSON.parse(step["data-says"]).keys.sort
  end

  test "Profile in the example keeps what the app says of sharing and leaves out what only a real install could" do
    get tour_screen_path("profile")

    assert_select "#sharing .share-row .share-row__name", text: "Mum"
    assert_select "#sharing .share-row .share-row__name", text: "Kitchen display"
    assert_select "#sharing .share-row", 2
    assert_select "#sharing .dot--live", 2, "both are watching"
    assert_select "#sharing .dot--waiting", 0
    assert_select ".sharing__add a[data-tour=add-person]", text: "Add a person"
    assert_select ".sharing__add a[data-tour=add-device]", text: "Add a device"
    assert_select "#sharing dialog", 0, "the panel is a template until the example makes a link"
    Tour::Screens::PROFILE_LEFT_OUT.each do |first_words|
      assert_no_match(/#{Regexp.escape(first_words)}/, response.body, "“#{first_words}” belongs to a real install")
    end
    assert_select "[data-controller~=webauthn]", 0
  end

  test "the sharing templates are the app's own markup with the name left to fill in, and carry no secret" do
    get tour_screen_path("profile")

    Tour::Screens::TEMPLATES.fetch("profile").each do |template|
      assert_select "template[data-tour-template=#{template}]", 1, "#{template} is missing"
    end
    %w[display phone watch tablet].each do |icon|
      assert_select "template[data-tour-template=share-row-#{icon}] .share-row__name", text: "__TOUR_TEXT__"
      assert_select "template[data-tour-template=share-row-#{icon}] .icon-tile[title='A #{icon}']", 1
    end
    assert_select "template[data-tour-template=share-row-person] .initials", 1
    assert_select "template[data-tour-template=share-invite] .share-panel__title", text: /Send __TOUR_TEXT__ an invite/
    assert_select "template[data-tour-template=share-device] .share-panel__title", text: /Set up __TOUR_TEXT__/
    assert_select "template[data-tour-template=share-setup-qr] svg.share-qr[data-tour=qr-code]", 1
    assert_select "template[data-tour-template=share-composer-device] .icon-tile[title=Tablet][data-tour=tile-tablet]", 1

    assert_match %r{https://diaberry\.example\.com/(?:i|b|d)/example\d{9}}, response.body
    assert_no_match(/localhost|127\.0\.0\.1/, response.body, "an address that is for no one")
    templates = css_select("template[data-tour-template^=share-]").map(&:to_html).join
    assert_no_match(%r{/shares/\d|panel=\d}, templates, "ids are the database's, and a template has none")
    assert_no_match(/#{Regexp.escape(I18n.t("tour.steps.sharing.say.typed_person"))}|#{Regexp.escape(I18n.t("tour.steps.sharing.say.typed_device"))}/,
                    response.body.sub(/placeholder="Anna"/, ""), "the names are filled in from what is written")
  end

  test "step 7 starts on Profile with no hops of its own: every press is the example's" do
    @user.update!(tour_finished_at: nil)
    travel_to Time.utc(2026, 8, 21, 12) do
      get diary_path
    end

    step = css_select("#tour .tour-step[data-key=sharing]").first
    assert_equal tour_screen_path("profile", length: nil, start: nil), step["data-src"]
    assert_nil step["data-hops"]
    assert_equal %w[copy device device_copy device_link device_name link name person qr setup tablet typed_device typed_person],
                 JSON.parse(step["data-says"]).keys.sort
  end

  test "every screen the tour names has a copy in every set" do
    Tour::Screens::SETS.product(Tour::Screens::NAMES).each do |set, name|
      assert Tour::Screens.file(set, name).exist?, "#{set}/#{name} is missing"
    end
  end

  private

  def shell_of(body) = Nokogiri::HTML5(body).at_css("div.shell").to_html

  def directives_of(policy)
    policy.split(";").map { it.strip.split(" ") }.to_h { |name, *values| [ name, values.map { |v| v.start_with?("'nonce-") ? "nonce" : v } - [ "nonce" ] ] }
  end
end
