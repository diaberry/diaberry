require "test_helper"

class ReportsTest < ActionDispatch::IntegrationTest
  TODAY = Date.new(2026, 8, 21)

  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    Tag.seed_library!
    travel_to Time.utc(2026, 8, 21, 12)
    seed(14)
  end

  teardown { travel_back }

  def seed(days, value: 120)
    (0...days).each do |back|
      date = TODAY - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import((0...1440).step(15).map { |minute|
        { measured_at: midnight + minute.minutes, value_mgdl: value,
          source_uid: "r-#{date}-#{minute}", day: date }
      })
      Treatment.import([
        { occurred_at: midnight + 8.hours, day: date, kind: "bolus", insulin: 6.0,
          source_uid: "b-#{date}" },
        { occurred_at: midnight, day: date, kind: "temp_basal", rate: 0.9,
          duration_min: 1440.0, automatic: true, source_uid: "tb-#{date}" }
      ])
      DayStat.recompute(date, user: @user)
    end
  end

  # ---- the builder -----------------------------------------------------

  test "the builder offers two presets and highlights the one that matches" do
    get reports_path

    assert_response :success
    assert_select ".preset__title", text: "For my clinic"
    assert_select ".preset__title", text: "For me"
    assert_select ".preset--on .preset__title", text: "For my clinic"
    assert_select "input[type=submit][value='Make report']"
  end

  test "choosing the other preset highlights it instead" do
    get reports_path(sections: Report::PRESETS["me"].select { |_, on| on }.keys.index_with { "1" })

    assert_select ".preset--on .preset__title", text: "For me"
  end

  test "a hand-picked set of sections matches no preset" do
    get reports_path(sections: { "agp" => "1" })

    assert_select ".preset--on", 0
    # The panel opens with the page, and its toggle says so. The toggle is a
    # link now, and whether the panel is open is a `?open=` on every link the
    # builder draws — inferred from the preset only when nothing says (§8.7).
    assert_select ".disclosure__body:not([hidden])"
    assert_select "a[aria-expanded=true]", text: "Hide what is included"
  end

  # It used to be inferred from the preset alone, so turning a section back on
  # until the set matched a preset again shut the panel under the hand that was
  # using it (a user report).
  test "the panel stays open while the sections are being picked" do
    on = Report::PRESETS["clinic"].select { |_, value| value }.keys.index_with { "1" }

    get reports_path(sections: on, open: "1")

    assert_select ".disclosure__body:not([hidden])"
    assert_select "a[aria-expanded=true]", text: "Hide what is included"
    # And every link in the builder carries that, because each one navigates
    # the builder's own frame and the frame's URL is where the state lives.
    assert_select ".preset[href*='open=1']", 2
    assert_select ".toggle[href*='open=1']"
  end

  test "Hide what is included closes it, whatever the sections say" do
    get reports_path(sections: { "agp" => "1" }, open: "0")

    assert_select ".disclosure__body[hidden]"
    assert_select "a[aria-expanded=false]", text: "Select what is included"
  end

  # The builder answers inside its own frame, so none of this moves the page.
  test "the builder is a frame, and Make report leaves it" do
    get reports_path

    assert_select "turbo-frame#report_builder .preset-grid"
    assert_select "turbo-frame#report_builder form[data-turbo-frame=_top] " \
                  "input[type=submit][value='Make report']"
  end

  test "the six sections can each be toggled" do
    get reports_path

    assert_select ".toggle-row", 6
    Report::SECTIONS.each { assert_select ".toggle-row__title", text: it[:title] }
    # the clinic preset leaves the diary and daily charts out
    assert_select ".toggle--on", 4
  end

  test "daily charts are refused for a period longer than a month" do
    get reports_path(length: 90)

    assert_select ".toggle-row--blocked .toggle-row__title", text: "Daily charts"
    assert_select ".toggle-row--blocked .toggle-row__note", text: /31 days or fewer/
  end

  test "daily charts are offered for a fortnight" do
    get reports_path(length: 14)

    assert_select ".toggle-row--blocked", 0
  end

  test "asking for daily charts on a long period does not smuggle them in" do
    post reports_path, params: { length: 90, sections: { "agp" => "1", "daily" => "1" } }

    assert_not Report.sole.on?("daily")
    assert Report.sole.on?("agp")
  end

  test "a report cannot be made with nothing in it" do
    post reports_path, params: { length: 14, sections: {} }

    # an empty set falls back to the clinic preset rather than failing
    assert_equal 1, Report.count
    assert Report.sole.on?("ident")
  end

  test "the title follows the preset, or lists the sections" do
    post reports_path, params: { length: 14,
                                 sections: Report::PRESETS["clinic"].select { |_, on| on }.keys.index_with("1") }
    assert_equal "Clinic visit summary", Report.last.title

    post reports_path, params: { length: 14,
                                 sections: Report::PRESETS["me"].select { |_, on| on }.keys.index_with("1") }
    assert_equal "My full record", Report.last.title

    post reports_path, params: { length: 14, sections: { "agp" => "1" } }
    assert_equal "Glucose profile", Report.last.title
  end

  test "making a report freezes the period and the open questions" do
    Question.create!(text: "Ask about mornings")

    post reports_path, params: { length: 14, sections: { "visit" => "1", "agp" => "1" } }

    report = Report.sole
    assert_equal TODAY - 13, report.period_start
    assert_equal TODAY, report.period_end
    assert_equal [ "Ask about mornings" ], report.question_lines.map(&:text)
    assert_redirected_to report_path(report, length: 14)
  end

  test "a report's questions do not follow the live list afterwards" do
    Question.create!(text: "Frozen at creation")
    post reports_path, params: { length: 14, sections: { "visit" => "1" } }

    Question.delete_all
    Question.create!(text: "Added later")

    assert_equal [ "Frozen at creation" ], Report.sole.question_lines.map(&:text)
  end

  # You print the report before you go in, so normally nothing is ticked. Make
  # one after ticking a couple off and the paper has to say so, or it invites
  # you to ask them again in the room.
  test "a question already ticked off prints ticked" do
    Question.create!(text: "Still to ask")
    Question.create!(text: "Already asked", done: true)

    post reports_path, params: { length: 14, sections: { "visit" => "1" } }
    report = Report.sole

    assert_equal({ "Still to ask" => false, "Already asked" => true },
                 report.question_lines.to_h { [ it.text, it.done ] })

    get report_path(report)
    assert_select ".asked-line--done", 1
    assert_select ".asked-line--done", text: /Already asked/
  end

  test "a report made before the tick state was frozen reads as nothing ticked" do
    Question.create!(text: "An older question")
    post reports_path, params: { length: 14, sections: { "visit" => "1" } }
    # The shape reports used to store: one bare line per question.
    Report.sole.update!(questions_snapshot: "An older question\nAnd another")

    lines = Report.sole.reload.question_lines

    assert_equal [ "An older question", "And another" ], lines.map(&:text)
    assert_equal [ false, false ], lines.map(&:done)

    get report_path(Report.sole)
    assert_select ".asked-line", 2
    assert_select ".asked-line--done", 0
  end

  # ---- the viewer: toggles decide sections ------------------------------

  # The M9 acceptance criterion, as a property over every combination.
  test "every section renders when its toggle is on, and not when it is off" do
    markers = {
      "ident" => "My details",
      "agp" => "Ambulatory glucose profile",
      "basics" => "Daily glucose profiles",
      "daily" => "Day by day",
      "visit" => "What I want to ask"
    }
    Question.create!(text: "A question for the paper copy")

    markers.each_key do |key|
      Report.delete_all
      post reports_path, params: { length: 14, sections: { key => "1" } }
      get report_path(Report.sole)

      assert_response :success
      assert_select ".section-rule span", text: markers[key],
                    count: 1, message: "#{key} on should render #{markers[key]}"

      (markers.keys - [ key ]).each do |other|
        next if key == "agp" && other == "basics" # agp brings the profiles with it
        assert_select ".section-rule span", text: markers[other], count: 0,
                      message: "#{other} off should not render #{markers[other]}"
      end
    end
  end

  test "the always-on sections are there whatever the toggles say" do
    post reports_path, params: { length: 14, sections: { "visit" => "1" } }

    get report_path(Report.sole)

    assert_select ".section-rule span", text: "Time in ranges"
    assert_select ".section-rule span", text: "Glucose metrics"
    assert_select ".section-rule span", text: "Insulin"
  end

  test "the glucose profile section brings the daily profiles with it" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }

    get report_path(Report.sole)

    assert_select ".section-rule span", text: "Ambulatory glucose profile"
    assert_select ".section-rule span", text: "Daily glucose profiles"
    assert_select ".profile", 14
  end

  # ---- the viewer: content ---------------------------------------------

  test "my details name the person and the period" do
    post reports_path, params: { length: 14, sections: { "ident" => "1" } }

    get report_path(Report.sole)

    assert_select ".report-row b", text: "Mia Molvik"
    assert_select ".report-row b", text: "14 March 2001"
    assert_select ".report-row b", text: "8 Aug to 21 Aug (14 days)"
    assert_select ".report-row b", text: "3.9–10.0 mmol/L"
  end

  test "the range bands carry the consensus goals and say which were met" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }

    get report_path(Report.sole)

    assert_select ".ranges__goal", text: "≥ 70%"
    assert_select ".ranges__goal", text: "< 1%"
    assert_select ".ranges__row b.report-good", text: "100%"
    assert_select ".ranges__column rect", minimum: 1
  end

  test "the metric tiles mark each goal met or missed" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }

    get report_path(Report.sole)

    assert_select ".metric-tile__label", text: "Average glucose"
    assert_select ".metric-tile__label", text: "GMI"
    assert_select ".metric-tile__goal", text: /Goal: under 8\.6/
    assert_select ".metric-tile__value.report-good", minimum: 3
  end

  test "time in automated is left out when nothing knows it" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }
    get report_path(Report.sole)
    assert_select ".report-row span", text: "Time in automated"

    Treatment.temp_basals.update_all(automatic: false)
    DayStat.find_each { DayStat.recompute(it.day, user: @user) }

    get report_path(Report.sole)
    assert_select ".report-row span", text: "Time in automated", count: 0
  end

  test "the AGP draws bands and a median" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }

    get report_path(Report.sole)

    assert_select "path[fill='var(--violet-100)']"
    assert_select "path[fill='var(--violet-200)']"
    assert_select "path[stroke='var(--green-600)']"
  end

  test "day by day lists every day, newest first, with its three charts" do
    post reports_path, params: { length: 14, sections: { "daily" => "1" } }

    get report_path(Report.sole)

    assert_select ".day-page", 14
    titles = css_select(".day-page__title").map(&:text)
    assert_match(/21 Aug/, titles.first)
    assert_match(/8 Aug/, titles.last)
    assert_select ".day-page:first-of-type .chart", 3
  end

  test "insights appear without any way to add a question" do
    post reports_path, params: { length: 14, sections: { "trends" => "1" } }

    get report_path(Report.sole)

    assert_select ".section-rule span", text: "What stands out"
    assert_select ".insights .insight", minimum: 1
    # It is paper: nothing in the section can be pressed, and the classes that
    # used to be checked here went with Patterns' own rows (SPEC §8.4.2).
    assert_select ".insights form", 0
    assert_select ".insights button", 0
    assert_select ".insights a", 0
  end

  test "sections as an array is nothing toggled, not a crash" do
    get reports_path(sections: [ "agp" ])

    assert_response :success
  end

  test "turning the trends section off actually removes it" do
    post reports_path, params: { length: 14, sections: { "daily" => "1" } }

    get report_path(Report.sole)

    assert_select ".section-rule span", { text: "What stands out", count: 0 }
  end

  test "the questions section prints the frozen list with boxes to tick" do
    Question.create!(text: "Ask about mornings")
    post reports_path, params: { length: 14, sections: { "visit" => "1" } }

    get report_path(Report.sole)

    assert_select ".asked-line span", text: "Ask about mornings"
    assert_select ".asked-line__box"
  end

  test "the viewer hides the rail and carries print buttons" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }

    get report_path(Report.sole)

    assert_select ".rail", 0
    assert_select "button", text: "Save as PDF"
    assert_select "button", text: "Print"
    assert_select "[data-print=only]"
    assert_select ".report__footer span", text: /Generated by Diaberry/
  end

  test "a period with no readings says so rather than drawing empty charts" do
    post reports_path, params: { length: 14, start: "2020-01-01",
                                 sections: { "agp" => "1" } }

    get report_path(Report.sole)

    assert_response :success
    assert_select ".empty-panel .meta", text: /nothing to report/
    assert_select ".chart", 0
  end

  # ---- the list --------------------------------------------------------

  test "reports made are listed and can be deleted" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }

    get reports_path
    assert_select ".section-rule span", text: "Reports I have made"
    assert_select ".archive-row__date", text: "Glucose profile"

    assert_difference "Report.count", -1 do
      delete report_path(Report.sole)
    end
  end

  # "Last 2 weeks" is worked out from today, so a row that said it read
  # differently the next day. The row says the dates it was made for.
  test "a made report names its dates and when it was made, and reads the same tomorrow" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }

    get reports_path
    assert_select ".archive-row__period", text: "8 – 21 Aug, made 21 Aug 2026"

    travel 1.day do
      get reports_path
      assert_select ".archive-row__period", text: "8 – 21 Aug, made 21 Aug 2026"
    end
  end

  # The year follows the dates without a comma, which the line already has once.
  test "a report from last year names its year once, without two commas in a row" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }
    Report.sole.update_columns(period_start: Date.new(2025, 8, 4), period_end: Date.new(2025, 8, 17),
                               created_at: Time.utc(2025, 8, 18, 9))

    get reports_path
    assert_select ".archive-row__period", text: "4 – 17 Aug 2025, made 18 Aug 2025"
  end

  test "opening a report later shows the same numbers" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }
    report = Report.sole

    get report_path(report)
    first = css_select(".ranges__row b").map(&:text).map(&:strip)

    # far enough to prove the point, but inside the session's own lifetime
    travel 20.days do
      get report_path(report)
      assert_equal first, css_select(".ranges__row b").map(&:text).map(&:strip)
    end
  end

  test "the report needs a session" do
    post reports_path, params: { length: 14, sections: { "agp" => "1" } }
    report = Report.sole
    delete session_path

    get report_path(report)

    assert_redirected_to new_session_path
  end
  # A report is for reading: nothing in the header but the mark.
  test "a report hides the avatar and keeps a proper way back" do
    post reports_path, params: { length: 14, sections: { "ident" => "1", "agp" => "1" } }
    follow_redirect! if response.redirect?

    assert_select ".avatar-button", 0
    assert_select ".app-header__mark", 1
    # default_url_options carries the window, so match the path alone.
    assert_select "a.day__back[href^=?]", "/reports"
  end
  test "the builder does not narrate what it is about to make" do
    get reports_path

    # It is a submit input, so its text is a value.
    assert_select "input.pill--primary[value=?]", "Make report"
    assert_select ".meta", text: /section/, count: 0
  end
end
