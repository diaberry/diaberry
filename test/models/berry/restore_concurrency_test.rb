require "test_helper"

# Two things that only a committed database can show (SPEC §8.12.5): an AID
# that keeps uploading while a restore runs is not turned away, and what a
# restore wrote is sealed in the file on disk, not only when read through a
# model. Not transactional, on purpose: a write lock held by one connection is
# what the first one is about, and `Files` (SPEC §6.5) is the precedent for
# reading the bytes. It commits, so it cleans up after itself.
class Berry::RestoreConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  MADE = Time.utc(2026, 9, 30, 12)

  teardown { Diaberry::DevReset.call }

  def raw_bytes
    path = Rails.root.join(ActiveRecord::Base.connection_pool.db_config.database).to_s
    [ path, "#{path}-wal" ].filter_map { File.binread(it) if File.exist?(it) }.join
  end

  def a_diary_of(readings)
    user = build_a_small_diary
    Tag.create!(name: "zzmarker-tag-7f3a", position: 9)
    day = Date.new(2026, 8, 1)
    base = day.in_time_zone("UTC")
    GlucoseReading.insert_all(Array.new(readings) do |i|
      at = base + (i * 60).seconds
      { measured_at: at, value_mgdl: 90 + i % 90, source_uid: "bulk-#{i}", day: Zones::Timeline.for(user).day_of(at) }
    end)
    written_berry_lines(user, now: MADE)
  end

  def in_a_new_account
    Diaberry::DevReset.call
    user = create_user(name: "Newcomer Nilsen", units: "mgdl", timezone: "America/New_York")
    Current.user = user
    user
  end

  test "an AID keeps uploading while a restore runs, and nothing it sends is turned away" do
    lines = a_diary_of(40_000)
    user = in_a_new_account
    arrived = Concurrent::Array.new
    failures = Concurrent::Array.new
    latencies = Concurrent::Array.new
    stop = Concurrent::AtomicBoolean.new(false)

    uploader = Thread.new do
      sent = 0
      until stop.true?
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        at = Time.utc(2026, 11, 1) + sent.minutes
        begin
          intake = Beacon::Intake.new(user: user)
          intake.entries([ { "type" => "sgv", "sgv" => 120, "date" => (at.to_f * 1000).to_i, "direction" => "Flat" } ])
          intake.finish!
          arrived << "sgv-#{at.to_i}"
        rescue StandardError => e
          failures << e.class.name
        end
        latencies << Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
        sent += 1
        sleep 0.02
      end
    end

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Berry::Restore.new(berry_source(lines), user: user, batch: 2_000).run
    took = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    stop.make_true
    uploader.join

    assert_empty failures, "an upload was refused while the restore ran"
    assert_operator arrived.length, :>, 5, "the uploader had time to send something"
    assert_equal arrived.sort, GlucoseReading.where(source_uid: arrived).pluck(:source_uid).sort, "every upload landed"
    assert_equal 40_002, GlucoseReading.where("source_uid LIKE 'bulk-%' OR source_uid IN ('sgv-1', 'sgv-2')").count
    assert_operator latencies.max, :<, 4.0, "an upload waited longer than a phone would, at #{latencies.max.round(2)} s"
    puts "  restore of #{lines.last['counts'].values.sum} records took #{took.round(1)} s; " \
         "#{arrived.length} uploads landed meanwhile, the slowest took #{latencies.max.round(3)} s"
  end

  test "what a restore wrote is sealed in the database file, not only when read through a model" do
    lines = a_diary_of(200)
    in_a_new_account
    Berry::Restore.new(berry_source(lines), user: User.sole_user).run

    bytes = raw_bytes
    assert_includes bytes, "zzmarker-tag-7f3a", "a plain column is visible, so the file is being read"
    [ "Mia Molvik", "Ask about the night lows", "Night lows", "Trying a lower basal", "Split the dinner bolus",
      "Fiasp tail felt longer", "Duration of Insulin Action", "Tokyo" ].each do |plain|
      assert_not_includes bytes, plain, "#{plain} is on disk in the clear"
    end
  end
end
