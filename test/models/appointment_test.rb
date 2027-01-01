require "test_helper"

# The frozen numbers on a kept visit, and how a visit kept before
# Appointments 2.0 degrades rather than inventing what it never recorded.
class AppointmentTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)

  # A label leaves the year out only while it is this year's, so the clock has
  # to stand still or these tests break every January.
  setup do
    travel_to TODAY.in_time_zone("UTC").noon
    @user = create_user(timezone: "UTC")
  end

  teardown { travel_back }

  # ---- the current shape ----------------------------------------------

  test "a kept visit reads back its distribution, its split and its cards" do
    snapshot = kept(v2).snapshot

    assert_not snapshot.legacy?
    assert snapshot.tir?
    assert_equal 79, snapshot.tir_target
    assert_equal 5, snapshot.tir_stack.length
    # Third bucket is :target — the fill is asked of Buckets at render time, so
    # a palette change never has to reach back into a kept record.
    assert_equal [ 1.0, "var(--green-500)" ], snapshot.tir_stack.third
    assert_equal "59.8", snapshot.insulin_total
    assert_equal "34.8", snapshot.basal_units
    assert_equal "25.0", snapshot.bolus_units
  end

  test "a card carries the unit and the tone frozen with it" do
    card = kept(v2).snapshot.cards.find { it.label == "Variability" }

    assert_equal "33", card.value
    assert_equal "%", card.unit
    assert_equal "green", card.tone
  end

  # The threshold that applied at the time is the one that stays.
  test "a tone frozen as warn stays warn" do
    data = v2(rows: [ row("variability", "Variability", "44", "%", "warn") ])

    assert_equal "warn", kept(data).snapshot.cards.sole.tone
  end

  test "the pill reads the real dates of the window it froze" do
    visit = kept(v2, window_start: Date.new(2026, 8, 6), window_end: Date.new(2026, 8, 19))

    assert_equal "6 – 19 Aug", visit.snapshot.period
  end

  test "the pill spans two months when the window did" do
    visit = kept(v2, window_start: Date.new(2026, 7, 28), window_end: Date.new(2026, 8, 10))

    assert_equal "28 Jul – 10 Aug", visit.snapshot.period
  end

  # Old enough to need saying which year, or the date is ambiguous.
  test "the pill names the year once the visit is not from this one" do
    visit = kept(v2, window_start: Date.new(2025, 3, 1), window_end: Date.new(2025, 3, 14))

    assert_equal "1 – 14 Mar, 2025", snapshot_for(visit).period
  end

  test "the archive row states the percentage in range" do
    assert_equal "79% in range", kept(v2).snapshot.tir_label
  end

  # ---- the insulin treatment ------------------------------------------

  # The wide card takes the place the carbs card would have had.
  test "insulin goes wide when there is no carbs card" do
    snapshot = kept(v2(rows: [ average_row, insulin_row, variability_row ])).snapshot

    assert snapshot.wide_insulin?
    assert_not snapshot.carbs?
    assert_equal [ "Average glucose", "Variability" ], snapshot.cards.map(&:label),
                 "the wide card is drawn separately, so it leaves the grid"
  end

  test "insulin stays a compact card beside a carbs card" do
    snapshot = kept(v2(rows: [ average_row, insulin_row, carbs_row, variability_row ])).snapshot

    assert_not snapshot.wide_insulin?
    assert snapshot.carbs?
    assert_includes snapshot.cards.map(&:label), "Average insulin"
  end

  test "insulin cannot go wide with no split behind it" do
    data = v2(rows: [ average_row ]).except("insulin")

    assert_not kept(data).snapshot.wide_insulin?
  end

  # ---- the grid fills its rows ----------------------------------------

  test "the column count comes from how many cards there are" do
    assert_equal 3, columns_for(6)
    assert_equal 3, columns_for(5)
    assert_equal 2, columns_for(4)
    assert_equal 3, columns_for(3)
    assert_equal 2, columns_for(2)
  end

  # A lone card stretching beats a lone card beside a hole.
  test "a single card takes the whole row" do
    assert_equal 1, columns_for(1)
  end

  test "the odd card out spans two columns to close its row" do
    assert grid(5).span_last?
    assert_not grid(6).span_last?
    assert_not grid(4).span_last?
    assert_not grid(1).span_last?
  end

  # ---- visits kept before Appointments 2.0 ----------------------------

  test "a visit kept before the redesign renders every metric it holds" do
    snapshot = kept(v1).snapshot

    assert snapshot.legacy?
    assert_equal [ "Time in range", "Average glucose", "Average insulin" ],
                 snapshot.cards.map(&:label)
    assert_equal "72%", snapshot.cards.first.value
  end

  # You cannot reconstruct a frozen window's distribution after the fact, and
  # inventing one for a clinical record is not an option.
  test "a visit kept before the redesign has no distribution and no split" do
    snapshot = kept(v1).snapshot

    assert_not snapshot.tir?
    assert_nil snapshot.tir_target
    assert_empty snapshot.tir_stack
    assert_not snapshot.wide_insulin?
    assert_nil snapshot.insulin_total
  end

  # In old data an absent metric and a zero are indistinguishable, so dropping
  # the zeros would delete legitimate ones.
  test "a visit kept before the redesign keeps a zero it recorded" do
    data = [ { "label" => "Carbs a day", "value" => "0 g" } ]

    assert_equal [ "Carbs a day" ], kept(data).snapshot.cards.map(&:label)
  end

  test "a visit kept before the redesign is not colour coded" do
    assert_equal [ "plain" ], kept(v1).snapshot.cards.map(&:tone).uniq
  end

  # Its span label is the only thing it recorded about the period, which makes
  # it the one place the relative wording is honest.
  test "a visit kept before the redesign falls back to its span label" do
    visit = kept(v1, window_start: nil, window_end: nil, period_label: "Last 2 weeks")

    assert_equal "Last 2 weeks", visit.snapshot.period
  end

  test "a visit kept before the redesign still states its percentage in range" do
    assert_equal "72% in range", kept(v1).snapshot.tir_label
  end

  test "a visit with no time in range row at all states nothing" do
    assert_nil kept([ { "label" => "Sensor wear", "value" => "90%" } ]).snapshot.tir_label
  end

  # ---- the text -------------------------------------------------------

  test "questions and the note split into lines, blanks dropped" do
    visit = kept(v2, questions_text: "One\n\n  Two  \n", agreed_text: "Said this.\n\nAnd this.")

    assert_equal [ "One", "Two" ], visit.question_lines
    assert_equal [ "Said this.", "And this." ], visit.note_lines
  end

  test "a visit with no note has no note lines" do
    assert_empty kept(v2, agreed_text: "").note_lines
  end

  private

  def kept(data, **overrides)
    Appointment.create!({
      visited_on: TODAY,
      window_start: TODAY - 13,
      window_end: TODAY,
      period_label: "Last 2 weeks",
      stats_snapshot: data,
      questions_text: "A question",
      agreed_text: "A note"
    }.merge(overrides))
  end

  # Constructed directly so "today" is fixed without travelling.
  def snapshot_for(visit) = Appointments::FrozenSnapshot.new(visit, today: TODAY)

  def grid(count)
    kept(v2(rows: Array.new(count) { |i| row("m#{i}", "Metric #{i}", i.to_s, "%", "plain") })).snapshot
  end

  def columns_for(count) = grid(count).grid_columns

  def v2(rows: nil)
    {
      "version" => 2,
      "tir" => { "target" => 79,
                 "stack" => Glucose::Buckets::KEYS.map { { "key" => it.to_s, "pct" => 1.0 } } },
      "insulin" => { "total" => 59.8, "basal" => 34.8, "bolus" => 25.0 },
      "rows" => rows || [ average_row, variability_row ]
    }
  end

  # The shape written before Appointments 2.0: labels and values, nothing else.
  def v1
    [ { "label" => "Time in range", "value" => "72%" },
      { "label" => "Average glucose", "value" => "7.7 mmol/L" },
      { "label" => "Average insulin", "value" => "59.8 U" } ]
  end

  def average_row     = row("average", "Average glucose", "7.7", "mmol/L", "green")
  def insulin_row     = row("insulin", "Average insulin", "59.8", "U", "plain")
  def carbs_row       = row("carbs", "Carbs a day", "189", "g", "carb")
  def variability_row = row("variability", "Variability", "33", "%", "green")

  def row(key, label, value, unit, tone)
    { "key" => key, "label" => label, "value" => value, "unit" => unit, "tone" => tone }
  end
end
