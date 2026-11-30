require "test_helper"
require_relative "example_data"
require_relative "screen_maker"

# The tour's screens are copies of real ones, kept in the repo and handed over
# like files (SPEC §8.13). This is what keeps them true: it draws every screen
# again over the example data, in every set, and fails when a copy no longer
# says what the screen says.
#
#   TOUR=write bin/rails test test/tour
#
# remakes them. Run it after changing a screen the tour shows, and commit what
# moved. Nothing under `app/views/tour/screens/` is written by hand.
class SavedScreensTest < ActionDispatch::IntegrationTest
  # Where the real app draws each screen the tour plays on.
  PATHS = {
    "diary" => "/diary",
    "diary_month" => "/diary?length=30",
    # The seventeenth: a night with a dip and a temporary target after it, and a
    # lunch with insulin and carbs on board.
    "day" => "/days/#{Tour::Screens::DAY_OPENED.iso8601}",
    "patterns" => "/patterns",
    # What pressing the first claim answers, and what hiding the stress days does.
    "patterns_open" => "/patterns?open=#{Tour::Screens::PATTERN_OPENED}",
    "patterns_hide_stress" => "/patterns?hide%5B%5D=Stress",
    "therapy" => "/therapy",
    "therapy_devices" => "/therapy?section=#{Tour::Screens::THERAPY_SECTION}",
    "therapy_row" => "/therapy?section=#{Tour::Screens::THERAPY_SECTION}&open=#{Tour::Screens::THERAPY_ROW}",
    "appointments" => "/appointment",
    # What the desk is after a question is asked, ticked off, and kept with what
    # the care team said: the step's own words for both, which the cursor types.
    "appointments_kept" => ->(session) {
      session.post "/questions", params: { question: { text: I18n.t("tour.steps.appointments.say.typed_question") } }
      session.patch "/questions/#{Question.order(:id).last.id}", params: { question: { done: true } }
      session.post "/appointments", params: { length: 14, agreed_text: I18n.t("tour.steps.appointments.say.typed_said") }
      session.follow_redirect!
    },
    # Who's looking out for me, with two people and devices already watching.
    "profile" => "/profile",
    "reports" => "/reports",
    # The builder with its list of parts showing, and with the Diary switched on:
    # the addresses the links on the page lead to.
    "reports_open" => "/reports?open=1",
    "reports_diary" => "/reports?open=1&sections%5Bident%5D=1&sections%5Bagp%5D=1&sections%5Bbasics%5D=1&sections%5Btrends%5D=1&sections%5Bvisit%5D=1",
    # The report the builder makes from that, and the builder after it: the app
    # is asked to make it (a question is waiting, as it would be for a person who
    # has been writing them down), and the page it answers with is the screen.
    "report" => ->(session) {
      ReportsDrawn.make(session)
      session.follow_redirect!
    },
    "reports_made" => ->(session) {
      ReportsDrawn.make(session)
      session.get "/reports"
    },
    # What the app answers to the change the step makes: the switch flipped and a
    # reason written, saved without watching it. The reason is the step's own
    # words, so what the cursor types and what the timeline shows are one string.
    "therapy_saved" => ->(session) {
      session.patch "/therapy/settings/#{Tour::Screens::THERAPY_ROW}",
                    params: { section: Tour::Screens::THERAPY_SECTION, value: "true",
                              reason: I18n.t("tour.steps.therapy.say.typed") }
      session.follow_redirect!
    }
  }.freeze

  # The report the Reports step makes: the clinic's parts with the Diary added,
  # over a fortnight, with one question on the list.
  module ReportsDrawn
    QUESTION = "Is my overnight basal right?"

    def self.make(session)
      session.post "/questions", params: { question: { text: QUESTION } }
      session.post "/reports", params: {
        length: 14, sections: { ident: 1, agp: 1, basics: 1, trends: 1, visit: 1 }
      }
    end
  end

  WRITING = ENV["TOUR"] == "write"

  test "every screen is in the repo for every set, and says what the real screen says" do
    assert_equal Tour::Screens::NAMES.sort, PATHS.keys.sort, "a screen the tour plays on has no real address here"

    drawn = draw_every_screen
    stale = []

    drawn.each do |(set, name), html|
      file = Tour::Screens.file(set, name)
      if WRITING
        file.dirname.mkpath
        file.write(html)
      elsif !file.exist? || file.read != html
        stale << file.relative_path_from(Rails.root).to_s
      end
    end

    assert_empty stale, "These saved screens no longer match the real ones.\n" \
                        "Run `TOUR=write bin/rails test test/tour` and commit what moved:\n  #{stale.join("\n  ")}"
  end

  test "a saved screen carries nothing the stage's policy would refuse, and nothing that acts on its own" do
    Tour::Screens::SETS.product(Tour::Screens::NAMES).each do |set, name|
      html = Tour::Screens.file(set, name).read
      where = "#{set}/#{name}"

      assert_no_match(/\sstyle=/, html, "#{where}: a style attribute is refused by style-src")
      assert_no_match(/<script|<iframe|<object|<embed|<link|<meta/i, html, "#{where}: nothing in a copy loads or runs")
      assert_no_match(/\son[a-z]+=/i, html, "#{where}: an inline handler is refused by script-src")
      assert_no_match(/authenticity_token|data-turbo-permanent|live-refresh/, html, "#{where}: that belongs to the real page")
      assert_no_match(%r{(?:src|href|action)="https?://}, html, "#{where}: nothing in a copy points outside")

      assert_includes html, %(<span class="tour-badge" title="#{I18n.t("tour.example_hint")}">), "#{where}: it does not say it is an example"

      Tour::Screens::HOOKS.fetch(name, {}).each_key do |hook|
        assert_match(/data-tour="(?:[^"]* )?#{Regexp.escape(hook)}(?: [^"]*)?"/, html, "#{where}: the “#{hook}” hook is gone")
      end
    end
  end

  test "there is nothing in the folder that is not drawn" do
    expected = Tour::Screens::SETS.product(Tour::Screens::NAMES).map { |set, name| Tour::Screens.file(set, name).to_s }
    found = Dir[Tour::Screens.directory.join("*/*.html.erb")]

    assert_empty found - expected, "a saved screen that nothing draws any more; delete it"
  end

  private

  # One signed-in session, one world, every set. Everything is drawn with the
  # clock stopped (ExampleData::NOW), so that no word on a screen, from
  # "Yesterday" to "Loop ran just now", depends on when this ran.
  def draw_every_screen
    drawn = {}
    travel_to ExampleData::NOW do
      data = ExampleData.new.build
      sign_in_as(data.user)
      Glucose::Units::ALL.product(Clock::ALL).each do |units, clock|
        data.show_in(units: units, clock: clock)
        set = "#{units}_#{clock}"
        maker = ScreenMaker.new(integration_session)
        Tour::Screens::NAMES.each { |name| drawn[[ set, name ]] = maker.make(name, PATHS.fetch(name)) }
      end
    end
    drawn
  end
end
