require "test_helper"

# The running row (SPEC §8.4.3). No half-time verdicts: while it runs it shows
# progress and nothing else.
class Patterns::ExperimentRowTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  # Not `run`: that is Minitest's own, and shadowing it hands the runner an
  # Experiment where it expects a test.
  def experiment(**overrides)
    Experiment.create!({ text: "a walk after dinner", window: "evenings", days: 14,
                         started_on: TODAY, source: "manual" }.merge(overrides))
  end

  def row(experiment, **options) = Patterns::ExperimentRow.new(experiment, **options)

  test "a run in progress says which day of how many, and until when" do
    r = row(experiment(started_on: TODAY - 5))

    assert r.running?
    assert_equal "Experiment running", r.badge
    assert_equal "running", r.mark
    assert_equal "Day 6 of 14 · watching your evenings until #{I18n.l(TODAY + 9, format: '%-d %B')}.",
                 r.line
  end

  test "the first day is day one, and the last is the last" do
    assert_includes row(experiment(started_on: TODAY)).line, "Day 1 of 14"
    assert_includes row(experiment(started_on: TODAY - 13)).line, "Day 14 of 14"
  end

  test "the whole day is said as the whole day" do
    assert_includes row(experiment(window: "all")).line, "watching your whole day"
  end

  test "a run with a reason shows it, prefixed" do
    assert_equal "Why: my nurse suggested it", row(experiment(note: "my nurse suggested it")).note_line
    assert_nil row(experiment(note: nil)).note_line
  end

  test "a running row offers editing and stopping, and nothing else" do
    assert_equal %i[edit stop], row(experiment).action_keys
  end

  # ---- the verdicts (SPEC §8.4.3) ---------------------------------------

  def decided(verdict, before: 71.0, since: 84.0, ahead: 99, settles: nil, reason: nil,
              collided_with: nil, **overrides)
    delta = since && before ? since - before : nil
    half = settles ? 12.0 : 2.0
    experiment(**overrides).tap do |e|
      e.update!(verdict: verdict, decided_on: TODAY,
                verdict_data: { "verdict" => verdict, "reason" => reason,
                                "before_pct" => before, "since_pct" => since,
                                "delta" => delta,
                                "ci_low" => delta && delta - half,
                                "ci_high" => delta && delta + half,
                                "ahead_pct" => ahead, "settles_days" => settles,
                                "before_days" => 14, "since_days" => 14,
                                "coverage_before" => reason ? 41 : 100,
                                "coverage_since" => reason ? 57 : 100,
                                "collided_with" => collided_with })
    end
  end

  test "it worked says both numbers and how long it took" do
    r = row(decided("working", before: 71.0, since: 84.0))

    assert_not r.running?
    assert_equal "It worked", r.badge
    assert_equal "working", r.mark
    assert_equal "Time in range in your evenings went from 71% to 84% over two weeks.", r.line
  end

  test "no difference says the one number it stayed at" do
    r = row(decided("flat", before: 76.0, since: 77.1))

    assert_equal "No difference", r.badge
    assert_equal "Time in range in your evenings stayed at about 76% for two weeks.", r.line
  end

  test "went the other way says which way" do
    r = row(decided("other", before: 78.0, since: 67.0))

    assert_equal "Went the other way", r.badge
    assert_equal "Time in range in your evenings went from 78% down to 67% over two weeks.", r.line
  end

  # A run that moved and could not prove it is one verdict now, whichever way
  # it leaned: the direction is in the replay count, which is evidence, and not
  # in the badge, which would be a claim (a maintainer decision, §8.4.3).
  test "a coin toss that leaned hard says how hard, and what would settle it" do
    r = row(decided("coin_toss", before: 71.0, since: 79.0, ahead: 82, settles: 30,
                    window: "nights"))

    assert r.so_far?
    assert_equal "A coin toss", r.badge
    assert_equal "Time in range in your nights went from 71% to 79%, and two weeks cannot " \
                 "tell that from an ordinary swing: it came out ahead in 82 of 100 replays " \
                 "of these days; a month would.", r.line
  end

  test "a coin toss that leaned the other way is the same verdict" do
    r = row(decided("coin_toss", before: 80.0, since: 73.0, ahead: 18, settles: 90))

    assert_equal "A coin toss", r.badge
    assert_includes r.line, "it came out ahead in 18 of 100 replays of these days"
    assert_includes r.line, "three months would."
  end

  test "a coin toss admits that nothing might settle it" do
    r = row(decided("coin_toss", before: 73.0, since: 76.0, ahead: 64, settles: nil,
                    window: "mornings"))

    assert_equal "A coin toss", r.badge
    assert_equal "Time in range in your mornings went from 73% to 76%, and two weeks cannot " \
                 "tell that from an ordinary swing: it came out ahead in 64 of 100 replays " \
                 "of these days, and even three months might not.", r.line
  end

  test "a sensor that was off names the coverage of the thinner side" do
    r = row(decided("unclear", reason: "sensor"))

    assert_equal "Can't tell yet", r.badge
    assert_equal "Your sensor was off too much to compare: 41% of the days covered.", r.line
  end

  test "two changes within a week name each other" do
    other = experiment(text: "a later dinner")
    r = row(decided("unclear", reason: "collision", collided_with: other.id))

    assert_equal "You changed two things within a week: this and a later dinner. " \
                 "Neither can be judged on its own.", r.line
  end

  test "a bundled Therapy change says it is about the day" do
    r = row(decided("working", therapy_change_ids: [ 1, 2, 3 ]))

    assert_includes r.line, "You changed three settings that day, so this is about the day, " \
                            "not any one of them."
  end

  test "one Therapy change is not a bundle" do
    r = row(decided("working", therapy_change_ids: [ 7 ]))

    assert_not_includes r.line, "settings that day"
  end

  # ---- the two bars ------------------------------------------------------

  test "a decided row draws before and since, and only the since one is coloured" do
    before, since = row(decided("working", before: 71.0, since: 84.0)).bars

    assert_equal [ "71%", "before" ], [ before.label, before.caption ]
    assert_equal [ "84%", "since" ], [ since.label, since.caption ]
    assert_equal 26, before.height
    assert_equal 30, since.height
    assert_equal "var(--warm-200)", before.fill
    assert_equal "var(--green-500)", since.fill
    assert_equal :good, since.tone
  end

  test "only a run that worked gets the green bar" do
    assert_equal "var(--warm-200)", row(decided("other")).bars.last.fill
    assert_equal :warn, row(decided("other")).bars.last.tone
    assert_equal :quiet, row(decided("flat")).bars.last.tone
    assert_equal :quiet, row(decided("coin_toss")).bars.last.tone
  end

  test "a running row draws no bars, and neither does one with a number missing" do
    assert_empty row(experiment).bars
    assert_empty row(decided("unclear", since: nil, reason: "sensor")).bars
  end

  # ---- what you can do about it ------------------------------------------

  test "a decided row offers archiving, and stepping up a length while there is one" do
    assert_equal %i[archive longer], row(decided("working")).action_keys
    assert_equal %i[archive], row(decided("working", days: 90)).action_keys
  end

  test "asking the clinic is offered where an outside opinion is worth something" do
    assert_not row(decided("working")).ask?, "nothing to ask about a change that worked"
    assert row(decided("other")).ask?
    assert row(decided("coin_toss")).ask?,
           "a run that moved and could not prove it is exactly what a clinic is for"
    assert row(decided("unclear", reason: "sensor")).ask?
  end

  test "a verdict with a number missing has nothing to ask about" do
    assert_not row(decided("unclear", since: nil, reason: "sensor")).ask?
    assert_equal %i[archive longer], row(decided("unclear", since: nil, reason: "sensor")).action_keys
  end

  test "the question carries both numbers and reads in the first person" do
    r = row(decided("other", before: 78.0, since: 67.0, window: "evenings"))

    assert_equal "I tried a walk after dinner for two weeks and my evenings went from 78% to " \
                 "67% in range. What do you make of that?", r.ask
  end

  test "the question downcases the first letter of the run, whatever was typed" do
    r = row(decided("other", text: "Splitting the dinner bolus"))

    assert_includes r.ask, "I tried splitting the dinner bolus for"
  end

  test "a row is open when it is asked for, and always while it is being edited" do
    subject = experiment

    assert_not row(subject).open?
    assert row(subject, open: true).open?
    assert row(subject, editing: true).open?, "you cannot edit a row you cannot see"
  end
end
