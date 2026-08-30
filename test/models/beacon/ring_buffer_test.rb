require "test_helper"

# Two hours and six hundred rows, enforced on every write (SPEC §3.14).
class Beacon::RingBufferTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup { travel_to NOW }
  teardown { travel_back }

  test "documents older than two hours are pruned on write" do
    store("old", NOW - 3.hours)
    store("recent", NOW - 30.minutes)

    assert_equal [ "recent" ], DeviceStatusDocument.pluck(:source_uid)
  end

  test "the buffer never exceeds 600 rows" do
    rows = (1..610).map do |i|
      at = NOW - i.seconds
      { recorded_at: at, source_uid: "ds-#{i}", device: "Trio",
        document: { "_id" => "ds-#{i}" }.to_json,
        created_at: NOW, updated_at: NOW }
    end
    DeviceStatusDocument.insert_all(rows)

    store("newest", NOW)

    assert_equal Beacon::RingBuffer::CAP, DeviceStatusDocument.count
    assert_includes DeviceStatusDocument.pluck(:source_uid), "newest"
    assert_not_includes DeviceStatusDocument.pluck(:source_uid), "ds-610",
                        "the oldest go first"
  end

  test "the same _id upserts" do
    store("ds-1", NOW - 5.minutes, iob: 1.0)
    store("ds-1", NOW - 5.minutes, iob: 2.0)

    assert_equal 1, DeviceStatusDocument.count
    assert_in_delta 2.0, DeviceStatusDocument.sole.document["iob"], 0.0001
  end

  test "a document with no _id is keyed on the millisecond it was recorded" do
    at = NOW - 1.minute
    Beacon::RingBuffer.store({ "device" => "Trio" }, recorded_at: at, device: "Trio")

    assert_equal "ds-#{(at.to_f * 1000).round}", DeviceStatusDocument.sole.source_uid
  end

  test "the newest recorded_at is what the loop light reads" do
    store("a", NOW - 10.minutes)
    store("b", NOW - 2.minutes)

    assert_equal NOW - 2.minutes, Beacon::RingBuffer.newest_recorded_at
  end

  private

  def store(uid, at, iob: 1.0)
    Beacon::RingBuffer.store({ "_id" => uid, "device" => "Trio", "iob" => iob },
                             recorded_at: at, device: "Trio")
  end
end
