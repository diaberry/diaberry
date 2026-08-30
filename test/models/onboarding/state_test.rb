require "test_helper"

# What the wizard has collected so far, and when a step is done with you
# (SPEC §8.1).
class Onboarding::StateTest < ActiveSupport::TestCase
  test "when you were diagnosed is optional" do
    state = build

    assert state.complete?("diagnosed")
    assert_nil state.diagnosed_on
  end

  test "three fields make a date, and a wrong one makes none" do
    state = build(dx_day: "12", dx_month: "8", dx_year: "2025")
    assert_equal Date.new(2025, 8, 12), state.diagnosed_on

    assert_nil build(dx_day: "31", dx_month: "2", dx_year: "2025").diagnosed_on
    assert_nil build(dx_day: "12", dx_month: "8").diagnosed_on
    assert build(dx_day: "12").diagnosed_given?, "a half-filled date is still an attempt"
  end

  test "the summary says when, not what type" do
    labels = build.summary.map { it[:label] }

    assert_includes labels, "Diagnosed"
    assert_not_includes labels, "Diabetes"
    assert_equal "Not given", build.summary.find { it[:label] == "Diagnosed" }[:value]
    assert_equal "12 Aug 2025",
                 build(dx_day: "12", dx_month: "8", dx_year: "2025")
                   .summary.find { it[:label] == "Diagnosed" }[:value]
  end

  private

  def build(**attributes) = Onboarding::State.new(attributes.stringify_keys)
end
