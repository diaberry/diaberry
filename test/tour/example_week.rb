require "rake"

# The one week every saved tour screen is a picture of (SPEC §8.13).
#
# It is built here, in test code, and never in `app/`: the synthetic days come
# from the dev seed, and the line in SPEC §14 that keeps synthetic data out of
# production stays true because nothing the app ships can make any. The saved
# screens are fixtures that this class lets a test remake; the app only reads
# them.
#
# The week is fixed. The clock is stopped at midday on 19 August 2026 in Oslo, the
# account lives there, and the seed's own days are pinned by checksum
# (SPEC §12), so what is drawn is the same on every machine and on every run. A
# screen that comes out different from the one in the repo is a screen that
# changed, not a week that moved on.
class ExampleWeek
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
