require "test_helper"
require_relative "five_years"

# Moving house with five years of a closed loop's data (SPEC §8.12, §11.3): the
# file is written, the account erased, and the file taken into a new one, and
# memory stays flat the whole way. Run with PERF=1; it reports what it measured.
class BerryRestorePerfTest < ActiveSupport::TestCase
  include FiveYears

  SAMPLE_EVERY = 10 # chunks

  setup do
    skip "set PERF=1 to run the restore budget" unless ENV["PERF"].present?

    @user = create_user(timezone: "UTC")
    Current.user = @user
    seed_five_years
    seed_five_years_of_on_board_samples
  end

  test "five years out, the account erased, and five years back in, flat in memory" do
    counts = { "reading" => GlucoseReading.count, "treatment" => Treatment.count, "on_board_sample" => OnBoardSample.count }
    made = Time.current

    Tempfile.create([ "diaberry", ".berry" ], binmode: true) do |file|
      written = clock { Berry::Writer.new(user: @user, io: file, now: made).write }
      file.flush
      assert_equal counts, written.slice(*counts.keys)
      puts "  written: #{(file.size / 1_048_576.0).round(1)} MB in #{written.values.sum} records, #{@elapsed.round(1)} s"

      checked = clock { Berry::Check.call(file.path) }
      assert_equal counts, checked.counts.slice(*counts.keys)
      puts "  checked: #{@elapsed.round(1)} s"

      Dir.mktmpdir do |dir|
        with_copies_in(snapshots: Pathname(dir).join("s"), backups: Pathname(dir).join("b")) { Account.erase! }
      end
      assert_equal 0, GlucoseReading.count
      user = create_user(name: "Newcomer Nilsen", timezone: "Europe/Oslo")
      Current.user = user

      samples = []
      seen = 0
      GC.start
      result = clock do
        Berry::Restore.new(file.path, user: user, observer: lambda { |progress|
          next unless progress[:phase] == "filing" && ((seen += 1) % SAMPLE_EVERY).zero?

          GC.start
          samples << GC.stat(:heap_live_slots)
        }).run
      end
      rate = counts.values.sum / @elapsed

      assert_equal counts, result.inserted.slice(*counts.keys)
      assert_equal counts, { "reading" => GlucoseReading.count, "treatment" => Treatment.count, "on_board_sample" => OnBoardSample.count }
      assert_equal GlucoseReading.distinct.count(:day), DayStat.count, "every day that has readings has its totals"
      assert_operator samples.length, :>=, 4, "expected several samples across the restore"

      growth = (samples.last - samples.first).to_f / samples.first
      puts "  restored: #{counts.values.sum} machine rows in #{@elapsed.round(1)} s (#{rate.round} a second), " \
           "live objects #{samples.first} to #{samples.last} (#{(growth * 100).round(1)}% growth)"
      assert_operator growth, :<, 0.5, "live objects should not grow with the size of the file"
    end
  end

  private

  def clock
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield.tap { @elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started }
  end
end
