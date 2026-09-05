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

  test "a row is open when it is asked for, and always while it is being edited" do
    subject = experiment

    assert_not row(subject).open?
    assert row(subject, open: true).open?
    assert row(subject, editing: true).open?, "you cannot edit a row you cannot see"
  end
end
