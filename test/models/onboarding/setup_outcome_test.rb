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
    assert_equal "In Trio: Settings / Services / Nightscout, then turn on Allow Uploads and Upload Glucose. We pick it up the second it starts sending.",
                 outcome.note
    assert outcome.desaturate
    assert_equal [ "I turned it on", "Set this up later" ], outcome.actions.map(&:label)
  end

  # The one thing "nothing has arrived" must never be said over: the app is
  # sending, and the door is turning its password down.
  test "a password refused since the account was made says so, and offers a new one" do
    UploadCredential.mint!(claimed: true).first.saw_refusal!

    outcome = subject(started_at: NOW - 2.minutes)

    assert_equal "refused", outcome.outcome
    assert_equal "The password in Trio is not this account's.", outcome.title
    assert_match(/every upload is being turned down/, outcome.sub)
    assert_not outcome.bar_visible
    assert outcome.desaturate
    assert_equal [ "Give me a new password", "I fixed it" ], outcome.actions.map(&:label)
    assert_equal "/onboarding/new_password", outcome.actions.first.path
    assert_not outcome.enter?
  end

  test "a refusal from before the screen started counting is not this screen's" do
    credential = UploadCredential.mint!(claimed: true).first
    credential.update_columns(last_refused_at: NOW - 20.minutes)

    outcome = subject(started_at: NOW - 3.minutes)

    assert_equal "waiting", outcome.outcome
  end

  test "an upload that has landed outranks a refusal" do
    credential = UploadCredential.mint!(claimed: true).first
    credential.saw_refusal!
    credential.saw_upload!(device: "Trio")

    assert_equal "ok", subject.outcome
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

  # The two weeks the diary opens on, complete. At one week the second sat
  # blank on the diary for up to a minute (user report: "3-5 days still not loaded").
  test "auto-enter once two weeks are in, not one" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    publish(state: "running", days: 0, target: Nightscout::Backfill::EVERYTHING)
    assert_not subject.enter?, "nothing has landed yet"

    publish(state: "running", days: 7, target: Nightscout::Backfill::EVERYTHING)
    assert_not subject.enter?, "the second week is still in flight"

    publish(state: "running", days: 14, target: Nightscout::Backfill::EVERYTHING)
    assert subject.enter?, "two weeks is the door, not the finish"
  end

  # The job publishes after every window. A minute with nothing new, before the
  # door is reached, is a Nightscout taking its time or one that has stopped —
  # and the person should not be the one waiting on it either way.
  test "a walk silent for a minute offers the door and keeps the bar honest" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    publish(state: "running", days: 7, target: 14, updated_at: NOW - 30.seconds)
    outcome = subject
    assert_equal "ok", outcome.outcome, "half a minute is a request in flight"
    assert outcome.bar_visible
    assert_empty outcome.actions

    publish(state: "running", days: 7, target: 14, updated_at: NOW - 2.minutes)
    outcome = subject
    assert_equal "import-slow", outcome.outcome
    assert_equal "Your history is taking a while.", outcome.title
    assert_equal "The first days are in. The next week has not landed yet.", outcome.sub
    assert_not outcome.bar_visible
    assert outcome.desaturate
    assert_not outcome.enter?, "offered, not opened"
    assert_equal [ "Enter Diaberry" ], outcome.actions.map(&:label)

    publish(state: "running", days: 0, target: 14, updated_at: NOW - 2.minutes)
    assert_equal "We asked Trio for it, and nothing has come back yet.", subject.sub

    publish(state: "running", days: 14, target: 90, updated_at: NOW - 2.minutes)
    assert subject.enter?, "past the door, silence is the older history's business"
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

  def publish(state:, days:, target:, updated_at: NOW)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: state, days: days, target: target, updated_at: updated_at })
  end
end
