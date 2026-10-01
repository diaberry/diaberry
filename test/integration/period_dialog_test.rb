require "test_helper"

class PeriodDialogTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 19, 12)
    seed_a_fortnight
  end

  teardown { travel_back }

  def seed_a_fortnight
    (0..40).each do |back|
      date = Current.today - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import([ { measured_at: midnight + 8.hours, value_mgdl: 120,
                                source_uid: "r#{date}", day: date } ])
      DayStat.recompute(date, user: @user)
    end
  end

  test "the dialog is closed until the period label is clicked" do
    get diary_path

    assert_select "dialog[open]", 0
    assert_select "a.period__label[href*='period=1']"
  end

  test "the dialog opens with the current window as its draft" do
    get diary_path(period: 1)

    assert_select "dialog[open]"
    assert_select ".dialog__head span", text: "Which period?"
    assert_select ".chip[aria-pressed=true]", text: "2 weeks"
    assert_select ".dialog__preview", text: "Last 2 weeks"
    assert_select ".meta", text: "up to today"
  end

  test "a length chip changes the draft without changing the window" do
    get diary_path(period: 1, draft_length: 30)

    assert_select ".chip[aria-pressed=true]", text: "1 month"
    assert_select ".dialog__preview", text: "Last month"
    # the page behind still shows the fortnight
    assert_select ".calendar--desktop .day-cell:not(.day-cell--filler)", 14
  end

  # And the calendar lights the month it just chose. It used to light whatever
  # the draft's own two ends were, which is not the window Save builds once the
  # draft reaches today: on a fortnight, pressing "1 month" left the fortnight
  # lit while Save meant the last thirty days, so the reader concluded they had
  # to go and tap a first day as well (a user report).
  # The dialog used to open on the month the window *began* in, so a fortnight
  # over the turn of a month showed the old one and today was not on the sheet
  # at all (user report: "its september and the calendar picker shows august").
  test "the dialog opens on the month the window ends in" do
    travel_to Time.utc(2026, 9, 3, 12)
    seed_a_fortnight

    get diary_path(period: 1)

    assert_select ".menu__button", text: /September/
    assert_select ".month-step svg", 2
    assert_select ".menu__button i svg", 2
    # …and today is on the sheet, as the band's own edge.
    assert_select ".mini-calendar a.is-edge", text: "3"
  ensure
    travel_back
  end

  # A window over a past stretch opens where that stretch is, not on now.
  test "a historical window opens on its own month" do
    get diary_path(period: 1, draft_start: "2026-06-01", draft_length: 14)

    assert_select ".menu__button", text: /June/
  end

  test "a length chip lights the days Save would take" do
    get diary_path(period: 1, draft_length: 30)

    # Today is 19 August, so Save takes 21 July to 19 August: on the August
    # sheet that is the 1st to the 19th, with today as the band's own edge.
    assert_select ".mini-calendar a.is-edge", text: "19"
    assert_select ".mini-calendar a.in-draft", text: "1"
    assert_select ".mini-calendar a.in-draft", text: "18"
    lit = css_select(".mini-calendar a.is-edge, .mini-calendar a.in-draft").length
    assert_equal 19, lit, "every August day of the last thirty is lit"
    # Fourteen, and starting on the 6th, is what the stale draft used to light.
    assert_select ".mini-calendar a.is-edge", text: "6", count: 0
  end

  test "picking a first day previews a span rather than a named period" do
    get diary_path(period: 1, draft_start: "2026-08-01", draft_length: 14)

    assert_select ".dialog__preview", text: "1 Aug – 14 Aug"
    assert_select ".mini-calendar a.is-edge", text: "1"
    assert_select ".mini-calendar a.is-edge", text: "14"
    assert_select ".mini-calendar a.in-draft", text: "7"
  end

  test "future days cannot be picked" do
    get diary_path(period: 1, cal: "2026-08")

    assert_select ".mini-calendar button[disabled]", text: "20"
    assert_select ".mini-calendar a", text: "19"
  end

  test "the month and year menus move the mini calendar" do
    get diary_path(period: 1, cal: "2026-03")

    assert_select ".menu__button", text: /March/
    assert_select ".menu__button", text: /2026/
    assert_select ".mini-calendar a", text: "31"
  end

  test "save applies the draft to the window" do
    get diary_path(period: 1, draft_start: "2026-08-01", draft_length: 14)

    save = css_select(".dialog__foot a.pill--primary").first
    assert_equal "Save", save.text.strip

    get save["href"]

    assert_response :success
    assert_select ".period__label", text: "1 – 14 Aug"
    assert_select "dialog[open]", 0
  end

  # Saving a draft that reaches today from a window that does not: the URL has
  # to name no start at all, or `default_url_options` hands it back the start
  # the dialog was opened on and Save appears to do nothing (SPEC §8.2.1).
  test "save from a past window can return the draft to today" do
    get diary_path(length: 14, start: "2026-07-23", period: 1,
                   draft_start: (Current.today - 13).iso8601)

    save = css_select(".dialog__foot a.pill--primary").first
    assert_equal "/?length=14", save["href"]

    get save["href"]

    assert_select ".period__label", text: "Last 2 weeks"
  end

  test "cancel leaves the window where it was" do
    get diary_path(period: 1, draft_start: "2026-07-01", draft_length: 30)

    cancel = css_select(".dialog__foot a.pill").first
    get cancel["href"]

    assert_select ".period__label", text: "Last 2 weeks"
  end

  test "the dialog is a turbo frame so clicking inside it does not reload the page" do
    get diary_path(period: 1)

    assert_select "turbo-frame#period-dialog"
    assert_select "turbo-frame#period-dialog .mini-calendar a[data-turbo-frame]", 0
  end
  test "the mini-calendar carries the span the preview needs" do
    get diary_path(length: 30, period: 1)

    assert_select ".mini-calendar[data-controller=?]", "range-preview"
    assert_select ".mini-calendar[data-range-preview-span-value=?]", "30"
  end

  test "the mark links home without the window in tow" do
    get diary_path(length: 90, start: (Date.current - 100).iso8601)

    assert_select "a.app-header__mark[href=?]", "/"
  end
  # The dialog used to be the diary's alone, so there was no way to change the
  # period from any other screen.
  test "every screen that shows the period control can open the dialog" do
    [ diary_path(period: 1), patterns_path(period: 1),
      appointment_desk_path(period: 1), reports_path(period: 1) ].each do |path|
      get path

      assert_response :success
      assert_select "dialog[open] .mini-calendar", 1, "no dialog on #{path}"
    end
  end

  test "the dialog keeps you on the screen that opened it" do
    get patterns_path(period: 1)

    assert_select ".dialog__close[href^=?]", "/patterns"
    assert_select ".mini-calendar a[href^=?]", "/patterns", minimum: 1
    assert_select ".dialog__foot a[href^=?]", "/patterns", minimum: 2
  end

  test "the dialog carries the screen's other state along" do
    get reports_path(period: 1, sections: { "agp" => "1" })

    assert_select ".mini-calendar a[href*=?]", "sections", minimum: 1
  end

  test "the desk lives at /appointment" do
    assert_equal "/appointment", appointment_desk_path

    get "/appointment"
    assert_response :success
  end
end
