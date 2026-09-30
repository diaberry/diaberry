require "test_helper"

# The export has to stay flat in memory whatever it covers: five years is about
# half a million readings, and buffering that would be hundreds of megabytes
# (SPEC §11.3).
#
# The integration harness collapses a streaming body into a string, so these
# walk the raw Rack body instead — which is what a real server does.
class ExportMemoryTest < ActionDispatch::IntegrationTest
  YEARS = 5
  DAYS = YEARS * 365
  PER_DAY = 288
  SAMPLE_EVERY = 3 # chunks
  # zip_kit writes its output in 64 KB blocks; a body that had been buffered
  # into a string would come through as one chunk the size of the whole.
  MAX_CHUNK = 128 * 1024

  setup do
    skip "set PERF=1 to run the export budgets" unless ENV["PERF"].present?

    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    seed_five_years
  end

  # The CSV download is a zip that zip_kit deflates as it writes, so the chunks
  # are its 64 KB blocks of compressed bytes, not one per row. Streaming shows as
  # many blocks and none of them anywhere near the size of the whole; a body
  # buffered into a string would arrive as one.
  test "five years of the four files stream out as a zip in chunks, not one string" do
    chunks = 0
    bytes = 0
    largest = 0
    elapsed = nil
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    Tempfile.create([ "diaberry-export", ".zip" ], binmode: true) do |archive|
      walk(csv_export_path(span: "all")) do |chunk|
        chunks += 1
        bytes += chunk.bytesize
        largest = [ largest, chunk.bytesize ].max
        archive.write(chunk)
      end
      archive.flush
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      Zip::File.open(archive.path) do |zip|
        assert_equal %w[ README.txt readings.csv treatments.csv insulin.csv carbs.csv ], zip.entries.map(&:name)

        expected_rows.each do |name, rows|
          lines = 0
          zip.get_input_stream(name) { |io| io.each_line { lines += 1 } }
          assert_equal rows + 1, lines, "#{name}: a header and every row"
        end
      end
    end

    assert_operator chunks, :>=, 10, "one block at a time, not one huge string"
    assert_operator largest, :<=, MAX_CHUNK, "no chunk is a meaningful part of the whole"
    puts "  CSV zip: #{chunks} chunks, largest #{(largest / 1024.0).round} KB, " \
         "#{(bytes / 1_048_576.0).round(1)} MB deflated, #{elapsed.round(1)} s to stream"
  end

  # The real point: live objects must not grow with the rows still to come.
  test "memory stays flat while a five-year export streams" do
    samples = []
    seen = 0

    GC.start
    walk(csv_export_path(span: "all")) do |_chunk|
      seen += 1
      next unless (seen % SAMPLE_EVERY).zero?
      GC.start
      samples << GC.stat(:heap_live_slots)
    end

    assert_operator samples.length, :>=, 4, "expected several samples across the walk"
    first = samples.first
    last = samples.last
    growth = (last - first).to_f / first

    puts "  live objects: #{first} at the start, #{last} at the end " \
         "(#{(growth * 100).round(1)}% growth across #{seen} chunks)"
    assert_operator growth, :<, 0.5,
                    "live objects should not grow with the size of the export"
  end

  # The .berry is one gzip stream (SPEC §8.12), so the chunks are the gzip
  # writer's own blocks. It carries on-board samples too, so the seed gets some
  # (a budget only guards what its seed exercises).
  test "five years stream out as a .berry in chunks, and every row is in it" do
    seed_five_years_of_on_board_samples
    chunks = 0
    bytes = 0
    largest = 0
    elapsed = nil
    counts = nil
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    Tempfile.create([ "diaberry-export", ".berry" ], binmode: true) do |file|
      walk(berry_export_path) do |chunk|
        chunks += 1
        bytes += chunk.bytesize
        largest = [ largest, chunk.bytesize ].max
        file.write(chunk)
      end
      file.flush
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      inflated = 0
      Zlib::GzipReader.open(file.path) do |gzip|
        assert_equal "berry", JSON.parse(gzip.readline)["t"]
        gzip.each_line { |line| inflated += line.bytesize; counts = JSON.parse(line)["counts"] if line.start_with?(%({"t":"end")) }
      end
      puts "  .berry: #{(bytes / 1_048_576.0).round(1)} MB gzipped, #{(inflated / 1_048_576.0).round} MB of text, " \
           "#{chunks} chunks, largest #{(largest / 1024.0).round} KB, #{elapsed.round(1)} s to stream"
    end

    assert_equal GlucoseReading.count, counts["reading"]
    assert_equal Treatment.count, counts["treatment"]
    assert_equal OnBoardSample.count, counts["on_board_sample"]
    assert_operator chunks, :>=, 10, "one block at a time, not one huge string"
    assert_operator largest, :<=, MAX_CHUNK, "no chunk is a meaningful part of the whole"
  end

  test "memory stays flat while a five-year .berry streams" do
    seed_five_years_of_on_board_samples
    samples = []
    seen = 0

    GC.start
    walk(berry_export_path) do |_chunk|
      seen += 1
      next unless (seen % SAMPLE_EVERY).zero?
      GC.start
      samples << GC.stat(:heap_live_slots)
    end

    assert_operator samples.length, :>=, 4, "expected several samples across the walk"
    growth = (samples.last - samples.first).to_f / samples.first
    puts "  live objects (.berry): #{samples.first} at the start, #{samples.last} at the end " \
         "(#{(growth * 100).round(1)}% growth across #{seen} chunks)"
    assert_operator growth, :<, 0.5, "live objects should not grow with the size of the export"
  end

  private

  # The session cookie exactly as the browser would send it back.
  def session_cookie
    Array(response.headers["set-cookie"] || response.headers["Set-Cookie"])
      .flat_map { it.split("\n") }
      .map { it.split(";").first }
      .compact_blank
      .join("; ")
  end

  # Calls the app through Rack so the body arrives as the Enumerator the
  # controller built, rather than as a buffered string. Exports are POSTs that
  # carry a fresh WebAuthn assertion (SPEC §6.1), so each walk mints a proof
  # first and sends the session cookie now holding its challenge.
  def walk(path, &block)
    proof = passkey_proof
    env = Rack::MockRequest.env_for("http://www.example.com#{path}",
                                    method: "POST",
                                    params: { credential: proof },
                                    "HTTP_COOKIE" => session_cookie)
    status, _headers, body = Rails.application.call(env)

    assert_equal 200, status, "the export should have been served"
    body.each(&block)
  ensure
    body.close if body.respond_to?(:close)
  end

  def seed_five_years
    today = Current.today
    shape = Array.new(PER_DAY) { |i| 100 + (i % 60) * 3 }

    (0...DAYS).each_slice(90) do |slice|
      rows = []
      slice.each do |back|
        date = today - back
        midnight = date.in_time_zone("UTC").beginning_of_day
        shape.each_with_index do |value, i|
          rows << { measured_at: midnight + (i * 5).minutes, value_mgdl: value, trend: nil,
                    source_uid: "e-#{date}-#{i}", day: date }
        end
      end
      GlucoseReading.insert_all(rows)
    end

    seed_five_years_of_treatments
  end

  # A budget only guards what its seed exercises: without meals, SMBs and temp
  # basals the three treatment files would be five headers and this would
  # measure nothing. Roughly what a closed loop writes in a day.
  def seed_five_years_of_treatments
    today = Current.today

    (0...DAYS).each_slice(90) do |slice|
      rows = []
      slice.each do |back|
        date = today - back
        midnight = date.in_time_zone("UTC").beginning_of_day
        add = ->(kind, at, label, **values) do
          rows << { occurred_at: midnight + at, day: date, kind: kind, label: label,
                    insulin: nil, carbs: nil, rate: nil, duration_min: nil, automatic: false,
                    source_uid: "x-#{date}-#{rows.length}" }.merge(values)
        end

        6.times { |i| add.("bolus", (7 + i * 3).hours, "Meal Bolus", insulin: 4.5, carbs: 40.0) }
        add.("carbs", 22.hours, "Carb Correction", carbs: 15.0)
        10.times { |i| add.("smb", (i * 2 + 1).hours + 5.minutes, "SMB", insulin: 0.3, automatic: true) }
        24.times { |i| add.("temp_basal", i.hours + 30.minutes, "Temp Basal", rate: 0.8 + (i % 5) * 0.1, duration_min: 30.0, automatic: true) }
        add.("note", 12.hours, "Walk")
      end
      Treatment.insert_all(rows)
    end
  end

  # What a loop uploads: a sample every five minutes of every day.
  def seed_five_years_of_on_board_samples
    today = Current.today

    (0...DAYS).each_slice(90) do |slice|
      rows = []
      slice.each do |back|
        date = today - back
        midnight = date.in_time_zone("UTC").beginning_of_day
        PER_DAY.times do |i|
          rows << { sampled_at: midnight + (i * 5).minutes, day: date, iob: 1.5, basal_iob: 0.5,
                    bolus_iob: 1.0, cob: 10.0, device: "Trio", source_uid: "s-#{date}-#{i}" }
        end
      end
      OnBoardSample.insert_all(rows)
    end
  end

  # What each file should hold, from the database, so a row lost or doubled
  # anywhere in the stream shows as a count that is off.
  def expected_rows
    {
      "readings.csv" => GlucoseReading.count,
      "treatments.csv" => Treatment.count,
      "insulin.csv" => Treatment.where(kind: %w[ bolus smb ]).where("insulin > 0").or(Treatment.temp_basals).count,
      "carbs.csv" => Treatment.where("carbs > 0").count
    }
  end
end
