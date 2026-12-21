# One deliberate change, watched for a fixed run (SPEC §3.21, §8.4.3).
#
# Four fields are the whole model: what you are trying, which part of the day to
# watch, how long, and optionally what made you try it. The comparison is time
# in range inside that window over the run, against the same number of days
# immediately before it started — never against the period selected at the top
# of the tab, and never from raw readings (SPEC §11, rule 8).
#
# **No half-time verdicts.** While it runs the row shows progress and nothing
# else. A three-day trend would be noise, and showing one would invite people to
# abandon a change before it could have worked.
class Experiment < ApplicationRecord
  encrypts :text
  encrypts :note

  # Which hours each window watches, and how each is said (SPEC §8.4.3).
  WINDOWS = {
    "all" => { hours: 0...24, chip: "the whole day", your: "your whole day", clock: "00:00–24:00" },
    "mornings" => { hours: 6...11, chip: "mornings", your: "your mornings", clock: "06:00–11:00" },
    "afternoons" => { hours: 11...17, chip: "afternoons", your: "your afternoons", clock: "11:00–17:00" },
    "evenings" => { hours: 17...24, chip: "evenings", your: "your evenings", clock: "17:00–24:00" },
    "nights" => { hours: 0...6, chip: "nights", your: "your nights", clock: "00:00–06:00" }
  }.freeze

  LENGTHS = {
    7 => { chip: "1 week", phrase: "a week" },
    14 => { chip: "2 weeks", phrase: "two weeks" },
    30 => { chip: "1 month", phrase: "a month" },
    90 => { chip: "3 months", phrase: "three months" }
  }.freeze

  SOURCES = %w[pattern therapy appointment manual].freeze
  VERDICTS = %w[working flat other coin_toss unclear].freeze

  # The ring the running row draws: a 44-radius circle's circumference.
  RING_LENGTH = 138.2

  # No `default_scope`: a soft delete that hides rows from every query is how a
  # collision check quietly stops seeing changes that happened.
  scope :kept, -> { where(deleted_at: nil) }
  scope :running, -> { where(state: "running") }
  scope :closed, -> { where(state: "closed") }
  scope :with_verdict, -> { where.not(verdict: nil) }
  scope :history, -> { kept.closed.where(outcome: "archived").with_verdict }
  # An answer nobody has read yet. Indexed on `(state, verdict, seen_at)`,
  # because the status line asks on every render that draws the header.
  scope :unseen, -> { kept.running.with_verdict.where(seen_at: nil) }
  scope :newest_first, -> { order(started_on: :desc, id: :desc) }

  validates :text, presence: true
  validates :window, inclusion: { in: WINDOWS.keys }
  validates :days, inclusion: { in: LENGTHS.keys }
  validates :source, inclusion: { in: SOURCES }
  validates :verdict, inclusion: { in: VERDICTS }, allow_nil: true

  # A change made three weeks ago has already produced its answer, so the job
  # runs for it now rather than at two in the morning.
  after_create_commit :decide_later, if: :backdated?

  # ---- dates and progress (SPEC §8.4.3) ---------------------------------

  # The first day *after* the run, which is what "until 27 August" means.
  def end_on = started_on + days

  def ready? = Current.today >= end_on

  # "Day 6 of 14". Never below one — a run started today is on its first day,
  # not its zeroth — and never past its own length.
  def progress = ((Current.today - started_on).to_i + 1).clamp(1, days)

  def ring_offset = (RING_LENGTH * (1 - progress / days.to_f)).round(1)

  def backdated? = started_on < Current.today

  def hours = WINDOWS.fetch(window)[:hours]

  # The next length up **that has not already gone by**. `started_on` does not
  # move when a run is extended (§8.4.3), so a length shorter than the run's own
  # age buys nothing: a 14-day run whose answer sat unread for a month came back
  # as "Day 30 of 30 · until 31 August" — a date in the past — and `ready?` was
  # true again the instant it was extended, so the job re-decided it on the data
  # it had already judged (user report: "when I press testing for longer it says 30
  # days oout of 30 ... thats strange"). Nil where nothing is left to watch, and
  # the row then offers no "For longer" at all.
  def next_length = LENGTHS.keys.find { it > days && Current.today < started_on + it }

  def bundled? = Array(therapy_change_ids).length > 1

  # ---- door two: a Therapy change (SPEC §8.11.3) ------------------------

  # Start watching the setting that just changed, or add it to the one already
  # watching today. Two settings moved on one day cannot be told apart, so they
  # become one experiment about the day and the verdict says so.
  def self.monitor!(entry, sheet:, units: nil)
    running = kept.running.find_by(source: "therapy", started_on: entry.changed_on)
    return running.bundle!(entry) if running

    create!(text: describe(entry, sheet: sheet, units: units), note: entry.reason.presence,
            window: "all", days: 14, started_on: entry.changed_on,
            source: "therapy", therapy_change_ids: [ entry.id ])
  end

  # "Max IOB → 6 → 8 U", or "Basal Rates → 3 segments changed". A first write
  # reads "Max IOB → 6 U": `Diff.delta` says "written down as 6 U" for one, and
  # after an arrow that reads oddly. A row of an override, temp target or preset
  # says which: "Duration in Override · Sleep → 1 h → 7 h".
  def self.describe(entry, sheet:, units: nil)
    row = sheet.setting(entry.setting_key)&.row(sheet.tree)
    return entry.setting_name if row.nil?

    change = if entry.kind == "written_down"
      Therapy::Value.format(row, entry.new_data, units: units)
    else
      Therapy::Diff.delta(row, entry.old_data, entry.new_data, units: units)
    end
    name = entry.group_name.present? ? "#{entry.setting_name} in #{entry.group_name}" : entry.setting_name
    "#{name} → #{change}"
  end

  # A second setting on the same day joins the first: the ids are appended and
  # the text stops naming any one of them.
  def bundle!(entry)
    ids = (Array(therapy_change_ids) + [ entry.id ]).uniq
    update!(therapy_change_ids: ids,
            text: I18n.t("patterns.experiments.bundle_text",
                         n: Insights::Words.cap(Insights::Words.number(ids.length)),
                         date: I18n.l(started_on, format: "%-d %B")))
    self
  end

  # ---- the verdict ------------------------------------------------------

  # One `day_stats` query for both stretches, one comparison, one write.
  # Written once: the job skips anything that already carries a verdict, so a
  # run's answer cannot change under the person after they have read it.
  def decide!
    result = Insights::Verdict.compute(before: before_days, since: since_days,
                                       seed: id, collision: collision&.id)
    update!(verdict: result.verdict.to_s, verdict_data: result.to_h.stringify_keys,
            decided_on: Current.today)
    result
  end

  # Another change close enough that neither can be told from the other. Closed
  # and stopped runs count — a change somebody gave up watching is still a
  # change — but deleted ones do not. Nearest start wins the naming, ties to the
  # lower id.
  # Deliberately not memoised: it is asked once, by `decide!`, and a remembered
  # answer would survive a change to `started_on` that invalidates it.
  def collision
    self.class.kept.where.not(id: id)
        .where(started_on: (started_on - Insights::Thresholds::COLLISION_DAYS)..
                           (started_on + Insights::Thresholds::COLLISION_DAYS))
        .select { overlaps?(it) }
        .min_by { [ (started_on - it.started_on).to_i.abs, it.id ] }
  end

  private

  def overlaps?(other) = hours.to_a.intersect?(other.hours.to_a)

  def before_days = day_entries(started_on - days, started_on - 1)
  def since_days = day_entries(started_on, started_on + days - 1)

  # `hourly` and nothing else (SPEC §11, rule 8): 180 days of readings is twice
  # what any screen may read, and the day vector answers it exactly.
  def day_entries(from, to)
    (from..to).map do |date|
      vector = DayVector.new(vectors[date])
      covered = vector.present? && vector.coverage(hours) >= Insights::Thresholds::VALID_DAY_COVERAGE
      tir = covered ? vector.tir(hours) : nil
      { tir: tir, valid: !tir.nil? }
    end
  end

  def vectors
    @vectors ||= DayStat.between(started_on - days, started_on + days - 1).index_by(&:day)
  end

  def decide_later = ExperimentVerdictJob.perform_later(id)
end
