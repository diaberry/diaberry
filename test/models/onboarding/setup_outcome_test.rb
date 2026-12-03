require "test_helper"

# What the setup screen says, and when it opens the door (SPEC §8.1).
#
# The rule this file exists to hold: **the screen never claims progress it
# cannot see.** Every stalled state stands still and offers a way past.
class Onboarding::SetupOutcomeTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    # The outcome is handed its own `now`, but the progress line is read as the
    # real clock sees it: a line that says "running" and was last touched a
    # quarter of an hour ago belongs to a walk that is gone and is not shown
    # (Nightscout::Backfill::STALLED_AFTER, SPEC §5.4). The lines below are stamped
    # in NOW's terms, so the clock stands there too.
    travel_to NOW
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    Nightscout::Backfill.clear_progress
  end

  test "a failed import says so, stands still and offers both ways out" do
    publish(state: "failed", days: 0, target: 90)

    outcome = subject

    assert_equal "nightscout-failed", outcome.outcome
    assert_equal "We could not reach your Nightscout.", outcome.title
    assert_equal "Check the address and password, or go in now and add your history later.", outcome.sub
    assert outcome.stalled?
    assert_not outcome.pulse?
    assert_not outcome.loading?
    assert_equal [ "Check the address", "Go in without history" ], outcome.actions.map(&:label)
    assert_not outcome.enter?
    assert_nil outcome.ending, "an ending is for a door that is open"
  end

  # The walk stopped because Nightscout did not answer, and has a try queued.
  # Nothing has given up, so nothing may say it could not reach it.
  test "a walk waiting to try again does not say it failed, and offers the door" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "unreachable")
    publish(state: "waiting", days: 28, target: 90)

    outcome = subject

    assert_equal "import-paused", outcome.outcome
    assert_equal "Your Nightscout is not answering.", outcome.title
    assert_equal "Diaberry will try again on its own. Go in now and your history will appear as it lands.",
                 outcome.sub
    assert outcome.stalled?
    assert_not outcome.pulse?, "nothing is moving, so nothing breathes"
    assert_not outcome.enter?, "offered, not opened"
    assert_equal [ "Enter Diaberry", "Try now" ], outcome.actions.map(&:label)
    try_now = outcome.actions.last
    assert_equal "/nightscout_connection/try_now", try_now.path
    assert_equal :post, try_now.method
    assert_not try_now.primary, "the door is the first offer; trying now is the second"
    assert_no_match(/could not reach/i, [ outcome.title, outcome.sub ].join(" "))
  end

  test "the same in Default, where the import borrowed an address" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "unreachable",
                                        forget_after_import: true)
    publish(state: "waiting", days: 0, target: 14)

    assert_equal "import-paused", subject.outcome
  end

  test "nothing to import and a reading already in lets you straight through" do
    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")

    outcome = subject

    assert_equal "ok", outcome.outcome
    assert_equal "Settling everything into place.", outcome.sub
    assert outcome.enter?
    assert_equal({ title: "Your Diaberry is ready.", sub: "It fills from Trio as the day goes." }, outcome.ending)
  end

  test "nothing heard yet, inside ten minutes, waits without alarming anyone" do
    UploadCredential.mint!(claimed: true)

    outcome = subject(started_at: NOW - 3.minutes)

    assert_equal "waiting", outcome.outcome
    assert_equal "Still waiting on Trio.", outcome.title
    assert_equal "The first reading usually lands within ten minutes. Nothing is lost by going in.", outcome.sub
    assert outcome.pulse?, "the day it is waiting for breathes"
    assert_not outcome.stalled?, "waiting is not a failure"
    assert_not outcome.loading?, "the steady title is for a load that is under way"
    assert_equal [ "Enter Diaberry" ], outcome.actions.map(&:label)
  end

  test "nothing heard after ten minutes says what to go and do" do
    UploadCredential.mint!(claimed: true)

    outcome = subject(started_at: NOW - 11.minutes)

    assert_equal "no-source", outcome.outcome
    assert_equal "Trio has not sent us anything yet.", outcome.title
    assert_equal "In Trio: Settings / Services / Nightscout, then turn on Allow Uploads and Upload Glucose.",
                 outcome.sub
    assert outcome.stalled?
    assert_not outcome.pulse?
    assert_equal [ "I turned it on", "Set this up later" ], outcome.actions.map(&:label)
  end

  # The one thing "nothing has arrived" must never be said over: the app is
  # sending, and the door is turning its password down.
  test "a password refused since the account was made says so, and offers a new one" do
    UploadCredential.mint!(claimed: true).first.saw_refusal!

    outcome = subject(started_at: NOW - 2.minutes)

    assert_equal "refused", outcome.outcome
    assert_equal "The password in Trio is not this account's.", outcome.title
    assert_equal "Trio is sending, but every upload is turned down. Paste the password again exactly as " \
                 "Diaberry showed it, or take a new one.", outcome.sub
    assert outcome.stalled?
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

  test "every load says the same title, and the steps are the sentence under it" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    publish(state: "running", days: 0, target: 14)
    outcome = subject
    assert_equal "Setting up your Diaberry", outcome.title
    assert outcome.loading?
    assert outcome.pulse?
    assert_not outcome.stalled?

    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")
    publish(state: "running", days: 7, target: 14)
    assert_equal "Setting up your Diaberry", subject.title, "the title does not change with the steps"
    assert_equal "Bringing your last two weeks across.", subject.sub
  end

  test "import progress maps onto the beat boundaries" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 0, target: 90)

    assert_equal "Saying hello to Trio.", subject.sub

    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")
    publish(state: "running", days: 9, target: 90)
    assert_equal "Your first reading is in.", subject.sub

    publish(state: "running", days: 45, target: 90)
    assert_equal "Bringing your last three months across.", subject.sub

    publish(state: "running", days: 90, target: 90)
    assert_equal "Settling everything into place.", subject.sub
  end

  # `34 * days / target < 12`, which is what the percentage thresholds said.
  test "the first reading's beat lasts for the first third of the walk" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")

    publish(state: "running", days: 4, target: 14)
    assert_equal "Your first reading is in.", subject.sub

    publish(state: "running", days: 5, target: 14)
    assert_equal "Bringing your last two weeks across.", subject.sub

    publish(state: "running", days: 7, target: Nightscout::Backfill::EVERYTHING)
    assert_equal "Your first reading is in.", subject.sub

    publish(state: "running", days: 14, target: 14)
    assert_equal "Settling everything into place.", subject.sub
  end

  test "an everything import settles at the door, and says where the older years are in the ending" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")
    publish(state: "running", days: Nightscout::Backfill::EVERYTHING, target: Nightscout::Backfill::EVERYTHING)

    outcome = subject

    assert_equal "Settling everything into place.", outcome.sub
    assert_equal "Your older years keep arriving behind you.", outcome.ending[:sub]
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
  test "a walk silent for a minute offers the door and stops breathing" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    publish(state: "running", days: 7, target: 14, updated_at: NOW - 30.seconds)
    outcome = subject
    assert_equal "ok", outcome.outcome, "half a minute is a request in flight"
    assert outcome.pulse?
    assert_not outcome.stalled?
    assert_empty outcome.actions

    publish(state: "running", days: 7, target: 14, updated_at: NOW - 2.minutes)
    outcome = subject
    assert_equal "import-slow", outcome.outcome
    assert_equal "Your history is taking a while.", outcome.title
    assert_equal "The first days are in. Go in now and the rest will appear as it lands.", outcome.sub
    assert outcome.stalled?
    assert_not outcome.pulse?
    assert_not outcome.enter?, "offered, not opened"
    assert_equal [ "Enter Diaberry" ], outcome.actions.map(&:label)

    publish(state: "running", days: 0, target: 14, updated_at: NOW - 2.minutes)
    assert_equal "Trio has not answered yet. Go in now and your history will appear as it lands.", subject.sub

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
    assert outcome.pulse?
    assert outcome.loading?
    assert_not outcome.enter?
  end

  test "an import unheard from for a minute says so and keeps the connection" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    outcome = subject(started_at: NOW - 2.minutes)

    assert_equal "import-quiet", outcome.outcome
    assert_equal "Your history has not started arriving.", outcome.title
    assert_equal "We asked Trio for it and nothing has come back yet. Go in now: Diaberry keeps asking.", outcome.sub
    assert outcome.stalled?
    assert_not outcome.enter?
    assert_equal [ "Enter Diaberry" ], outcome.actions.map(&:label)
  end

  test "a finished import lets you through" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "done", days: 14, target: 14)

    assert subject.enter?
  end

  test "nothing breathes whenever nothing is moving" do
    UploadCredential.mint!(claimed: true)

    assert subject(started_at: NOW - 3.minutes).pulse?, "waiting on a reading breathes"
    assert_not subject(started_at: NOW - 11.minutes).pulse?

    publish(state: "failed", days: 0, target: 90)
    assert_not subject.pulse?

    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 5, target: 90)
    assert subject.pulse?, "a walk that is actually walking keeps its breath"

    publish(state: "running", days: 5, target: 90, updated_at: NOW - 2.minutes)
    assert_not subject.pulse?, "and loses it when it has gone quiet"
  end

  test "once the door is open nothing breathes, and the title is still the steady one until the browser swaps it" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 14, target: 14)

    outcome = subject

    assert outcome.enter?
    assert_not outcome.pulse?
    assert outcome.loading?
    assert_equal "Setting up your Diaberry", outcome.title
  end

  test "Sidecar names Nightscout rather than an app" do
    @user.update!(source_mode: "sidecar", aid_app: nil)
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 0, target: 14)

    assert_equal "Saying hello to your Nightscout.", subject.sub

    publish(state: "running", days: 0, target: 14, updated_at: NOW - 2.minutes)
    assert_equal "Your Nightscout has not answered yet. Go in now and your history will appear as it lands.",
                 subject.sub, "a sentence that starts with it says it with a capital"
  end

  # ---- the ending ----

  test "a two-week import that is finished and found days says nothing more" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    day_with_readings(Date.new(2026, 8, 20))
    publish(state: "done", days: 14, target: 14)

    assert_equal({ title: "Your Diaberry is ready.", sub: nil }, subject.ending)
  end

  test "a two-week walk that has just asked for its second week says nothing more either" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 14, target: 14)

    assert_equal({ title: "Your Diaberry is ready.", sub: nil }, subject.ending)
  end

  test "a longer import says its older months keep arriving, where the door opens before the walk is done" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 14, target: 90)

    assert_equal "Your older months keep arriving behind you.", subject.ending[:sub]
  end

  test "a finished walk that found no day with data says so, and that it fills as readings arrive" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "done", days: 14, target: 14)

    assert_equal "Nothing to bring across yet. It fills as readings arrive.", subject.ending[:sub]
  end

  test "a Default account with nothing to import is told it fills from its app" do
    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")

    assert_equal "It fills from Trio as the day goes.", subject.ending[:sub]
  end

  test "a backup that has just been put back is already a diary, and promises nothing" do
    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")
    Rails.cache.write(Berry::Restore::PROGRESS_KEY,
                      { state: "done", phase: "finishing", done: 0, total: 0, at: (NOW - 1.hour).to_f })

    outcome = subject

    assert outcome.enter?
    assert_equal({ title: "Your Diaberry is ready.", sub: nil }, outcome.ending)
  end

  test "only an open door has an ending" do
    UploadCredential.mint!(claimed: true)
    assert_nil subject(started_at: NOW - 3.minutes).ending

    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    publish(state: "running", days: 7, target: 14)
    assert_nil subject.ending
  end

  private

  def subject(started_at: NOW - 1.minute)
    Onboarding::SetupOutcome.for(@user.reload, started_at: started_at, now: NOW)
  end

  def publish(state:, days:, target:, updated_at: NOW)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: state, days: days, target: target, updated_at: updated_at,
                        resume_at: (NOW + 5.minutes if state == "waiting") }.compact)
  end

  def day_with_readings(date)
    DayStat.create!(day: date, readings_count: 288, expected_count: 288, avg_mgdl: 120.0, pct_target: 80.0,
                    pct_low: 5.0, pct_high: 15.0, range_low_mgdl: 70.0, range_high_mgdl: 180.0)
  end
end
