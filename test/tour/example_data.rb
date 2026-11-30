require "rake"

# The example data every saved tour screen is a picture of (SPEC §8.13).
#
# It is built here, in test code, and never in `app/`: the synthetic days come
# from the dev seed, and the line in SPEC §14 that keeps synthetic data out of
# production stays true because nothing the app ships can make any. The saved
# screens are fixtures that this class lets a test remake; the app only reads
# them.
#
# The data is fixed. The clock is stopped at midday on 19 August 2026 in Oslo, the
# account lives there, and the seed's own days are pinned by checksum
# (SPEC §12), so what is drawn is the same on every machine and on every run. A
# screen that comes out different from the one in the repo is a screen that
# changed, not data that moved on.
class ExampleData
  NOW = Time.utc(2026, 8, 19, 10)
  ZONE = "Europe/Oslo"

  # Long enough for the longest period the tour changes to (a month) with a
  # margin, and for the rules Patterns draws on to have something to say.
  DAYS = 90

  attr_reader :user

  # Builds the world over whatever the test database holds (nothing: it is
  # emptied by the test's own transaction) and leaves the clock stopped; the
  # caller owns `travel_to`.
  def build
    seed_days
    @user = User.sole_user
    Current.user = @user
    tag_the_week
    settle_what_the_seed_leaves_unread
    keep_two_experiments
    keep_three_visits
    keep_three_reports
    connect_the_kitchen_display
    self
  end

  # The same account, drawn in another set of units and clock. Everything else
  # stays as it is: the standard target range, the days, the tags.
  def show_in(units:, clock:)
    @user.update!(units: units, clock: clock)
    Current.user = @user.reload
  end

  private

  def seed_days
    account = User.create!(
      name: "Mia Molvik", date_of_birth: Date.new(2001, 3, 14), diagnosed_on: Date.new(2025, 8, 12),
      source_mode: "default", aid_app: "trio", setup_finished_at: Time.current,
      units: "mmol", clock: "24h", low_mgdl: 70.0, high_mgdl: 180.0, timezone: ZONE
    )
    Current.user = account

    Rails.application.load_tasks unless Rake::Task.task_defined?("dev:seed_synthetic")
    Rake::Task["dev:seed_synthetic"].reenable
    asking = { "DAYS" => DAYS.to_s, "QUIET" => "1" }
    before = asking.keys.index_with { ENV[it] }
    ENV.update(asking)
    Rake::Task["dev:seed_synthetic"].invoke
  ensure
    ENV.update(before) if before
  end

  # The seed plants a verdict on every experiment it makes and leaves each one
  # unread, which the status line announces on every screen. The example is a
  # person who has looked.
  def settle_what_the_seed_leaves_unread
    Experiment.where(seen_at: nil).update_all(seen_at: Time.current)
  end

  # The seed leaves one run going and five answers nobody has archived, and the
  # app counts every one of those as running: the create card warns that three
  # experiments are already running, over a list that shows one. The example is a
  # person who tidies up. One answer is kept, because what a finished run looks
  # like is part of the step, and the rest are archived, where the app puts them
  # (the history behind "Past experiments").
  def keep_two_experiments
    kept = Experiment.kept.running.where(verdict: [ nil, "working" ]).pluck(:id)
    Experiment.kept.running.where.not(id: kept).update_all(state: "closed", outcome: "archived")
  end

  # Three visits kept on the appointment desk, a few weeks apart, each with what
  # was asked and what was said, the numbers frozen over the three months before it
  # as the desk freezes them. The words are the design's. The desk shows the newest
  # as "Last time" and the other two in the archive.
  VISITS = [
    [ Date.new(2026, 6, 3), "Is it normal to feel tired after a high?",
      "Keep logging for now. We will look at the pattern again in three months." ],
    [ Date.new(2026, 6, 24), "Are my night lows normal?\nShould I move my sensor site?",
      "Lower the basal from midnight to 4 am by 10%. Move the sensor to the other arm." ],
    [ Date.new(2026, 7, 15), "Why do my mornings run high?\nCan we try a lower overnight basal?",
      "Try taking the breakfast insulin 20 minutes earlier. Keep the overnight basal as it is." ]
  ].freeze

  def keep_three_visits
    VISITS.each do |day, asked, agreed|
      window = Window.new(end_date: day, days: 90, today: day)
      snapshot = Appointments::Snapshot.new(window, user: @user)
      Appointment.create!(
        visited_on: day, window_start: snapshot.window_start, window_end: snapshot.window_end,
        period_label: snapshot.period_label, stats_snapshot: snapshot.data,
        questions_text: asked, agreed_text: agreed
      )
    end
  end

  # Three reports already made, the way the builder makes them: the clinic's
  # summary for two of the visits and the full record between, each carrying what
  # was on the question list for it. Made on the visit's day, so the list says
  # when. The newest is first, as the app lists them.
  REPORTS = [
    [ VISITS[0], "clinic", 90 ],
    [ VISITS[1], "me", 30 ],
    [ VISITS[2], "clinic", 90 ]
  ].freeze

  def keep_three_reports
    REPORTS.each do |(day, asked, _), preset, days|
      sections = Report::PRESETS.fetch(preset)
      Report.create!(
        title: Report.title_for(sections), preset: preset, sections: sections,
        period_start: day - (days - 1), period_end: day,
        questions_snapshot: (sections["visit"] ? asked.split("\n").map { { text: it, done: false } } : []).to_json,
        created_at: day.in_time_zone(ZONE).change(hour: 9), updated_at: day.in_time_zone(ZONE).change(hour: 9)
      )
    end
  end

  # The seed's Mum has been reading for twelve days and its Kitchen display has
  # not connected yet. The example's two are both watching, as the design has them.
  def connect_the_kitchen_display
    display = Share.all.find { it.name == "Kitchen display" }
    display.update_columns(first_fetched_at: 9.days.ago, last_fetched_at: 3.minutes.ago)
  end

  # The design's week: stress on the three roughest days of the fortnight and
  # exercise on the two best, chosen by the day's own time in range so that
  # they stay the same days for as long as the seed does. Today is left alone;
  # it is half a day.
  def tag_the_week
    DayTag.delete_all
    stress = Tag.find_by!(name: "Stress")
    exercise = Tag.find_by!(name: "Exercise")

    days = DayStat.where(day: (Current.today - 13)..(Current.today - 1)).order(:pct_target, :day).to_a
    days.first(3).each { DayTag.create!(tag: stress, day: it.day) }
    days.last(2).each { DayTag.create!(tag: exercise, day: it.day) }
  end
end
