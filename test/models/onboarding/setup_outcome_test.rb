require "test_helper"

# What the setup screen says, and when it opens the door (SPEC §8.1).
#
# The rule this file exists to hold: **the screen never claims progress it
# cannot see.** Every stalled state hides the bar and offers a way past.
class Onboarding::SetupOutcomeTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    Nightscout::Backfill.clear_progress
  end

  test "a failed import says so, hides the bar and offers both ways out" do
    publish(state: "failed", days: 0, target: 90)

    outcome = subject

    assert_equal "nightscout-failed", outcome.outcome
    assert_equal "We could not reach your Nightscout.", outcome.title
    assert_equal "The address did not answer, or the password was turned down.", outcome.sub
    assert_not outcome.bar_visible
    assert outcome.desaturate
    assert_equal [ "Check the address", "Go in without history" ], outcome.actions.map(&:label)
    assert_not outcome.enter?
  end

  test "nothing to import and a reading already in lets you straight through" do
    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")

    outcome = subject

    assert_equal "ok", outcome.outcome
    assert_equal 100, outcome.percent
    assert outcome.enter?
  end

  test "nothing heard yet, inside ten minutes, waits without alarming anyone" do
    UploadCredential.mint!(claimed: true)

    outcome = subject(started_at: NOW - 3.minutes)

    assert_equal "waiting", outcome.outcome
    assert_equal "Still waiting on Trio.", outcome.title
    assert_equal "Everything else is ready. The first reading usually lands within ten minutes.",
                 outcome.sub
    assert_not outcome.bar_visible
    assert_not outcome.desaturate, "waiting is not a failure"
    assert_equal [ "Enter Diaberry" ], outcome.actions.map(&:label)
  end

  test "nothing heard after ten minutes says what to go and do" do
    UploadCredential.mint!(claimed: true)

    outcome = subject(started_at: NOW - 11.minutes)

    assert_equal "no-source", outcome.outcome
    assert_equal "Trio has not sent us anything yet.", outcome.title
    assert_equal "In Trio: Settings → Services → Nightscout, then turn Upload on. We pick it up the second it starts sending.",
                 outcome.note
    assert outcome.desaturate
    assert_equal [ "I turned it on", "Set this up later" ], outcome.actions.map(&:label)
  end

  test "import progress maps onto the beat boundaries" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 0, target: 90)

    assert_equal "Saying hello to Trio.", subject.sub

    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")
    publish(state: "running", days: 9, target: 90)
    assert_operator subject.percent, :>=, 52
    assert_equal "Your first reading is in.", subject.sub

    publish(state: "running", days: 45, target: 90)
    assert_equal "Bringing your last three months across.", subject.sub

    publish(state: "running", days: 90, target: 90)
    assert_equal "Settling everything into place.", subject.sub
  end

  test "everything says the older years keep arriving" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")
    publish(state: "running", days: Nightscout::Backfill::EVERYTHING,
            target: Nightscout::Backfill::EVERYTHING)

    assert_equal "The older years will keep arriving after you are inside.", subject.sub
  end

  test "auto-enter once the first week is in" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    publish(state: "running", days: 0, target: Nightscout::Backfill::EVERYTHING)
    assert_not subject.enter?, "nothing has landed yet"

    publish(state: "running", days: 7, target: Nightscout::Backfill::EVERYTHING)
    assert subject.enter?, "the first week is the door, not the finish"
  end

  # The first second of every import: queued, and not yet heard from. It used
  # to read as "done" and open the door onto an empty diary.
  test "an import that has not reported yet is starting, not done" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    outcome = subject(started_at: NOW - 5.seconds)

    assert_equal "ok", outcome.outcome
    assert_equal "Saying hello to Trio.", outcome.sub
    assert outcome.bar_visible
    assert_operator outcome.percent, :<, Onboarding::SetupOutcome::HELLO
    assert_not outcome.enter?
  end

  test "an import unheard from for a minute says so and keeps the connection" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    outcome = subject(started_at: NOW - 2.minutes)

    assert_equal "import-quiet", outcome.outcome
    assert_equal "Your history has not started arriving.", outcome.title
    assert_not outcome.bar_visible
    assert outcome.desaturate
    assert_not outcome.enter?
    assert_equal [ "Enter Diaberry" ], outcome.actions.map(&:label)
  end

  test "a finished import lets you through" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "done", days: 14, target: 14)

    assert subject.enter?
  end

  test "the bar hides whenever nothing is moving" do
    UploadCredential.mint!(claimed: true)

    assert_not subject(started_at: NOW - 3.minutes).bar_visible
    assert_not subject(started_at: NOW - 11.minutes).bar_visible

    publish(state: "failed", days: 0, target: 90)
    assert_not subject.bar_visible

    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 5, target: 90)
    assert subject.bar_visible, "a walk that is actually walking keeps its bar"
  end

  test "Sidecar names Nightscout rather than an app" do
    @user.update!(source_mode: "sidecar", aid_app: nil)
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 0, target: 14)

    assert_equal "Saying hello to your Nightscout.", subject.sub
  end

  private

  def subject(started_at: NOW - 1.minute)
    Onboarding::SetupOutcome.for(@user.reload, started_at: started_at, now: NOW)
  end

  def publish(state:, days:, target:)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: state, days: days, target: target })
  end
end
