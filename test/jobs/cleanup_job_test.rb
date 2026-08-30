require "test_helper"

# The nightly sweep. Everything it removes is something that has stopped being
# useful and started being a liability (SPEC §10).
class CleanupJobTest < ActiveSupport::TestCase
  test "a pending credential older than a week is discarded with its rows when no account exists" do
    travel_to 10.days.ago do
      UploadCredential.mint!(claimed: false)
      seed_a_day
    end

    assert_predicate User, :none?
    assert_equal 1, UploadCredential.count
    assert_operator GlucoseReading.count, :>, 0

    CleanupJob.perform_now

    assert_equal 0, UploadCredential.count
    assert_equal 0, GlucoseReading.count, "nothing else could have written them"
    assert_equal 0, Treatment.count
    assert_equal 0, DayStat.count
    assert_equal 0, DeviceStatusDocument.count
  end

  test "a pending credential is left alone while it is still fresh" do
    UploadCredential.mint!(claimed: false)
    seed_a_day

    CleanupJob.perform_now

    assert_equal 1, UploadCredential.count
    assert_operator GlucoseReading.count, :>, 0
  end

  # An account exists, so those rows are somebody's data whatever the state of
  # a leftover credential.
  test "a claimed account's data is never swept, however old a pending row is" do
    user = create_user
    Current.user = user
    seed_a_day
    travel_to 10.days.ago { UploadCredential.mint!(claimed: false) }

    CleanupJob.perform_now

    assert_equal 0, UploadCredential.count, "the stale credential still goes"
    assert_operator GlucoseReading.count, :>, 0, "but not the readings"
  end

  test "expired upload_setup links lose their secret" do
    live, = RevealLink.mint!(kind: "upload_setup", secret: "kq7f-8w2d-3m2p", app_label: "Trio")
    expired, = travel_to(10.days.ago) do
      RevealLink.mint!(kind: "upload_setup", secret: "aaaa-bbbb-cccc", app_label: "Trio")
    end

    CleanupJob.perform_now

    assert_equal "kq7f-8w2d-3m2p", live.reload.secret, "a link still in its week keeps it"
    assert_nil expired.reload.secret
    assert_not_nil expired.reload.id, "the row stays: the row is what the panel reads"
  end

  test "reveal links older than thirty days past expiry go" do
    user = create_user
    Current.user = user
    share, = Share.mint!(name: "Dad", kind: "person")
    recent = share.invite

    old, = travel_to(40.days.ago) { RevealLink.mint!(kind: "share_setup", share: share) }

    CleanupJob.perform_now

    assert RevealLink.exists?(recent.id), "still needed to say when the invite ran out"
    assert_not RevealLink.exists?(old.id)
  end

  test "the ring buffer is pruned even if nothing has written to it" do
    DeviceStatusDocument.create!(recorded_at: 5.hours.ago, source_uid: "old",
                                 document: { "device" => "Trio" })
    DeviceStatusDocument.create!(recorded_at: 5.minutes.ago, source_uid: "new",
                                 document: { "device" => "Trio" })

    CleanupJob.perform_now

    assert_equal [ "new" ], DeviceStatusDocument.pluck(:source_uid)
  end

  private

  def seed_a_day
    day = Date.current
    at = day.in_time_zone("UTC").noon
    GlucoseReading.import([ { measured_at: at, value_mgdl: 120, day: day, source_uid: "r1" } ])
    Treatment.import([ { occurred_at: at, day: day, kind: "bolus", insulin: 4.0, source_uid: "t1" } ])
    DeviceStatusDocument.create!(recorded_at: at, source_uid: "ds1", document: { "device" => "Trio" })
    DayStat.recompute(day, user: User.sole_user)
  end
end
