require "test_helper"

# Which questions a person is actually asked, and in what order (SPEC §8.1).
class Onboarding::StateTest < ActiveSupport::TestCase
  test "the Default path skips mdi and shows nsq" do
    state = build(treatment: "aid", source_mode: "default", ns_used: "yes")

    assert_not_includes state.visible_steps, "mdi"
    assert_includes state.visible_steps, "nsq"
    assert_includes state.visible_steps, "import"
    assert_equal "connect", state.next_step("aid")
    assert_equal "nsq", state.next_step("connect")
  end

  test "the Sidecar path skips nsq and import" do
    state = build(treatment: "aid", source_mode: "sidecar")

    assert_not_includes state.visible_steps, "nsq"
    assert_not_includes state.visible_steps, "import"
    assert_equal "name", state.next_step("connect"), "straight on to the questions"
  end

  test "import is skipped when Nightscout was never used" do
    state = build(treatment: "aid", source_mode: "default", ns_used: "no")

    assert_includes state.visible_steps, "nsq"
    assert_not_includes state.visible_steps, "import"
    assert_equal "name", state.next_step("nsq")
  end

  test "pens sees mdi and nothing after it" do
    state = build(treatment: "mdi")

    assert_includes state.visible_steps, "mdi"
    assert_equal "mdi", state.next_step("mdi"), "a dead end is a dead end"
    assert_equal "mdi", state.visible_steps.last
  end

  test "progress reaches 1.0 on setup" do
    state = build(treatment: "aid", source_mode: "default", ns_used: "yes")

    assert_in_delta 0.0, state.progress("welcome"), 0.001
    assert_in_delta 1.0, state.progress("setup"), 0.001
    assert_operator state.progress("name"), :>, state.progress("aid")
  end

  test "back walks the path that was actually taken" do
    state = build(treatment: "aid", source_mode: "sidecar")

    assert_equal "connect", state.previous_step("name")
    assert_equal "aid", state.previous_step("connect")
  end

  test "a step is incomplete until it has what it needs" do
    assert_not build(treatment: nil).complete?("treatment")

    state = build(treatment: "aid", source_mode: "sidecar")
    assert_not state.complete?("connect"), "Sidecar needs an address and a secret"
    state.nightscout_url = "https://a.example.com"
    state.nightscout_secret = "s"
    assert state.complete?("connect")

    # Default mode has nothing to type: the address and password are ours.
    assert build(treatment: "aid", source_mode: "default").complete?("connect")
  end

  test "the import step needs a range, and credentials unless the range is none" do
    state = build(treatment: "aid", source_mode: "default", ns_used: "yes")

    assert_not state.complete?("import")

    state.import_range = "none"
    assert state.complete?("import")

    state.import_range = "3m"
    assert_not state.complete?("import")
    state.nightscout_url = "https://a.example.com"
    state.nightscout_secret = "s"
    assert state.complete?("import")
  end

  test "when you were diagnosed is optional" do
    state = build(treatment: "aid", source_mode: "sidecar")

    assert state.complete?("diagnosed")
    assert_nil state.diagnosed_on
  end

  test "three fields make a date, and a wrong one makes none" do
    assert_equal Date.new(2025, 8, 12),
                 build(dx_day: "12", dx_month: "8", dx_year: "2025").diagnosed_on
    assert_nil build(dx_day: "31", dx_month: "2", dx_year: "2025").diagnosed_on
    assert build(dx_day: "12").diagnosed_given?, "a half-filled date is still an attempt"
  end

  test "the summary says when, not what type" do
    labels = build.summary.map { it[:label] }

    assert_includes labels, "Diagnosed"
    assert_not_includes labels, "Diabetes"
  end

  private

  def build(**attributes) = Onboarding::State.new(attributes.stringify_keys)
end
