require "test_helper"

# What the setup screen says while a backup is being put back (SPEC §8.1, §8.12.5).
# The rule is the screen's own: it never claims progress it cannot see, and it
# has no bar to claim it with: the days filling in at the end are the progress.
class Onboarding::SetupOutcomeRestoreTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 9, 30, 12)

  # `Restore.running?` reads the clock, so the clock is this test's.
  setup do
    travel_to NOW
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    Nightscout::Backfill.clear_progress
  end

  teardown { travel_back }

  def restoring(phase, done: 0, total: 0, at: NOW, state: "running")
    Rails.cache.write(Berry::Restore::PROGRESS_KEY, { state: state, phase: phase, done: done, total: total, at: at.to_f })
  end

  def subject(started_at: NOW - 1.minute, now: NOW, **options)
    Onboarding::SetupOutcome.for(@user, started_at: started_at, now: now, **options)
  end

  test "while it runs, the title is the steady one, the days breathe, and the door stays shut" do
    restoring("filing", done: 500_000, total: 1_000_000)

    outcome = subject

    assert_equal "restoring", outcome.outcome
    assert_equal "Setting up your Diaberry", outcome.title
    assert_equal "Bringing your readings across.", outcome.sub
    assert outcome.loading?
    assert outcome.pulse?
    assert_not outcome.stalled?
    assert_not outcome.enter?, "a diary half put back is not one to land on"
    assert_empty outcome.actions
  end

  test "each phase says what it is doing, in the words the profile's screen uses for the same restore" do
    sentences = %w[checking writing filing refiling totals finishing].map do |phase|
      restoring(phase, done: 0, total: 100)
      subject.sub
    end

    assert_equal [ "Reading your backup.", "Putting back what you wrote.", "Bringing your readings across.",
                   "Sorting your days by your time zones.", "Adding up your days.", "Nearly there." ], sentences
    assert_equal sentences, %w[checking writing filing refiling totals finishing].map { Berry::Beats::SAYS.fetch(it) }
  end

  test "just asked for, before a worker has picked it up, is already running" do
    Berry::Restore.enqueue(ActiveStorage::Blob.create_and_upload!(io: StringIO.new("x"), filename: "x.berry",
                                                                  content_type: "application/octet-stream"))

    outcome = subject(now: Time.current)

    assert_equal "restoring", outcome.outcome
    assert_equal "Reading your backup.", outcome.sub
  end

  test "a minute of silence stops the breathing and offers the door, which the restore outlasts" do
    restoring("refiling", at: NOW - 61.seconds)

    outcome = subject

    assert_equal "restore-slow", outcome.outcome
    assert_equal "Your history is taking a while.", outcome.title
    assert_equal "Years of readings take a few minutes to put back. Go in now and it carries on behind you.",
                 outcome.sub
    assert_not outcome.pulse?
    assert outcome.stalled?
    assert_equal [ "Enter Diaberry" ], outcome.actions.map(&:label)
    assert_equal "/onboarding/enter", outcome.actions.first.path
    assert_not outcome.enter?, "offered, not opened"
  end

  test "ten quiet minutes and it is no longer a restore that is running" do
    restoring("filing", done: 10, total: 100, at: NOW - 11.minutes)

    outcome = subject(now: NOW)

    assert_not_includes %w[restoring restore-slow], outcome.outcome
  end

  test "a restore that did not finish says so in its own words, and offers both ways on" do
    Berry::Restore.fail!

    outcome = subject

    assert_equal "restore-failed", outcome.outcome
    assert_equal "Your history did not come across.", outcome.title
    assert_equal "Bringing your history across did not finish. It is safe to try again.", outcome.sub
    assert outcome.stalled?
    assert_not outcome.pulse?
    assert_equal [ "Try again", "Go in without history" ], outcome.actions.map(&:label)
    assert_equal [ "/onboarding/restore_again", "/onboarding/enter" ], outcome.actions.map(&:path)
    assert_not outcome.enter?
  end

  test "a file that was refused says which kind of record and which line, and offers a way on" do
    Berry::Restore.fail!(Berry::Refused.new(:invalid, type: "treatment", line: 42))

    outcome = subject

    assert_equal "This backup has something Diaberry cannot use in it (treatment, line 42).", outcome.sub
  end

  test "with the file gone there is nothing to try again with" do
    Berry::Restore.fail!

    outcome = subject(can_retry: false)

    assert_equal [ "Go in without history" ], outcome.actions.map(&:label)
  end

  test "going in without history does not take the Nightscout away: it is not the import that failed" do
    Berry::Restore.fail!

    assert_equal "/onboarding/enter", subject.actions.last.path
    assert_no_match(/without_history/, subject.actions.last.path)
  end

  test "once it is done the screen says what it always says, with its clocks starting then" do
    @user.update!(source_mode: "sidecar")
    @user.create_nightscout_connection!(url: "https://ns.example.com", api_secret: "x", status: "ok")
    restoring("finishing", state: "done", at: NOW - 10.seconds)

    # Two hours since the account was made, and the walk it asked for has not
    # written a line: counted from the account, that is "history has not started".
    outcome = subject(started_at: NOW - 2.hours)

    assert_equal "ok", outcome.outcome, "counted from when the restore finished, the walk has its fair minute"
    assert_not outcome.enter?
  end

  test "without a restore the screen is exactly what it was" do
    Berry::Restore.clear_progress
    UploadCredential.mint!(claimed: true)

    outcome = subject(started_at: NOW - 3.minutes)

    assert_equal "waiting", outcome.outcome
    assert_equal "Still waiting on Trio.", outcome.title
  end
end
