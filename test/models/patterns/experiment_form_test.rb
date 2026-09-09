require "test_helper"

# The create card and the edit card are the same card (SPEC §8.4.3), so this
# is mostly about what each door is allowed to pre-select and what it cannot.
class Patterns::ExperimentFormTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  test "with no door it watches the whole day for a fortnight" do
    form = Patterns::ExperimentForm.new

    assert_equal "all", form.window
    assert_equal 14, form.days
    assert_not form.editing?
    assert_equal "What do you want to test?", form.label
    assert_equal "Start experiment", form.submit
  end

  test "a door can pre-select the window and the length" do
    form = Patterns::ExperimentForm.new(window: "nights", days: 30)

    assert_equal "nights", form.window
    assert_equal 30, form.days
  end

  test "anything the form does not offer falls back rather than reaching the database" do
    [ "teatime", "", nil, "Robert'); DROP TABLE" ].each do |value|
      assert_equal "all", Patterns::ExperimentForm.new(window: value).window
    end
    [ 21, 0, nil, "nine" ].each do |value|
      assert_equal 14, Patterns::ExperimentForm.new(days: value).days
    end
  end

  test "the chips say which one is on, and there are nine of them" do
    form = Patterns::ExperimentForm.new(window: "evenings", days: 90)

    assert_equal 5, form.windows.length
    assert_equal 4, form.lengths.length
    assert_equal [ "evenings" ], form.windows.select(&:selected).map(&:value)
    assert_equal [ 90 ], form.lengths.select(&:selected).map(&:value)
    assert_equal [ "the whole day", "mornings", "afternoons", "evenings", "nights" ],
                 form.windows.map(&:label)
    assert_equal [ "1 week", "2 weeks", "1 month", "3 months" ], form.lengths.map(&:label)
  end

  test "the promise names the day it will speak" do
    form = Patterns::ExperimentForm.new(days: 30)

    assert_equal "We will leave it alone until #{I18n.l(TODAY + 30, format: '%-d %B')}, " \
                 "then tell you what it did.", form.promise
  end

  test "an edit takes the run's own values, and its own words" do
    run = Experiment.create!(text: "a walk after dinner", note: "my nurse suggested it",
                             window: "evenings", days: 30, started_on: TODAY - 4,
                             source: "manual")
    form = Patterns::ExperimentForm.new(experiment: run)

    assert form.editing?
    assert_equal "a walk after dinner", form.text
    assert_equal "my nurse suggested it", form.note
    assert_equal "evenings", form.window
    assert_equal 30, form.days
    assert_equal "What are you testing?", form.label
    assert_equal "Save the change", form.submit
    assert_includes form.promise, I18n.l(TODAY + 26, format: "%-d %B"),
                    "the promise is about this run's own end, not a new one"
  end

  test "three running is a warning, not a wall" do
    assert_not Patterns::ExperimentForm.new(running_count: 2).over_limit?
    assert Patterns::ExperimentForm.new(running_count: 3).over_limit?
    assert Patterns::ExperimentForm.new(running_count: 9).over_limit?
  end

  test "an edit is never over the limit: it is not a fourth thing" do
    run = Experiment.create!(text: "x", window: "all", days: 14, started_on: TODAY,
                             source: "manual")

    assert_not Patterns::ExperimentForm.new(experiment: run, running_count: 5).over_limit?
  end

  test "a pattern's door names itself, and the rule it came from" do
    form = Patterns::ExperimentForm.new(window: "nights", rule: "low_days")

    assert_equal "pattern", form.source
    assert_equal "low_days", form.pattern_rule
    assert_equal "nights", form.window
  end

  test "with no rule it is a plain one" do
    form = Patterns::ExperimentForm.new

    assert_equal "manual", form.source
    assert_nil form.pattern_rule
  end

  test "a source the app has no door for is not taken" do
    assert_equal "manual", Patterns::ExperimentForm.new(source: "smuggled").source
  end

  test "the seventeen ideas are the design's, in the design's order" do
    ideas = Patterns::ExperimentForm.new.ideas

    assert_equal 17, ideas.length
    assert_equal "pre-bolusing 20 minutes at breakfast", ideas.first
    assert_equal "lowering my overnight basal", ideas[5]
    assert_equal "rotating injection sites weekly", ideas.last
    assert_equal ideas.uniq, ideas
  end
end
