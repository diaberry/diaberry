require "test_helper"
require_relative "five_years"

# The export has to stay flat in memory whatever it covers: five years is about
# half a million readings, and buffering that would be hundreds of megabytes
# (SPEC §11.3).
#
# The integration harness collapses a streaming body into a string, so these
# walk the raw Rack body instead — which is what a real server does.
class ExportMemoryTest < ActionDispatch::IntegrationTest
  include FiveYears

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

  # The .berry is one gzip stream (SPEC §8.12), locked whole with a password by
  # an age process that the response is piped through (SPEC §8.12.7), so the
  # chunks are what age writes, in blocks of its own. It carries on-board samples
  # too, so the seed gets some (a budget only guards what its seed exercises).
  test "five years stream out as a locked .berry in chunks, and every row is in it" do
    need_age
    seed_five_years_of_on_board_samples
    chunks = 0
    bytes = 0
    largest = 0
    elapsed = nil
    counts = nil
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    Tempfile.create([ "diaberry-export", ".berry" ], binmode: true) do |file|
      walk(berry_export_path, **lock_params) do |chunk|
        chunks += 1
        bytes += chunk.bytesize
        largest = [ largest, chunk.bytesize ].max
        file.write(chunk)
      end
      file.flush
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      assert Berry::Lock.locked?(file.path), "what came out is an age file, not a gzip"

      inflated = 0
      Berry::Lock.unlock(file.path, password: BERRY_PASSWORD) do |plain|
        Zlib::GzipReader.wrap(plain) do |gzip|
          assert_equal "berry", JSON.parse(gzip.readline)["t"]
          gzip.each_line { |line| inflated += line.bytesize; counts = JSON.parse(line)["counts"] if line.start_with?(%({"t":"end")) }
        end
      end
      puts "  .berry: #{(bytes / 1_048_576.0).round(1)} MB locked, #{(inflated / 1_048_576.0).round} MB of text, " \
           "#{chunks} chunks, largest #{(largest / 1024.0).round} KB, #{elapsed.round(1)} s to stream and lock"
    end

    assert_equal GlucoseReading.count, counts["reading"]
    assert_equal Treatment.count, counts["treatment"]
    assert_equal OnBoardSample.count, counts["on_board_sample"]
    assert_operator chunks, :>=, 10, "one block at a time, not one huge string"
    assert_operator largest, :<=, MAX_CHUNK, "no chunk is a meaningful part of the whole"
  end

  test "memory stays flat while a five-year .berry streams through age" do
    need_age
    seed_five_years_of_on_board_samples
    samples = []
    seen = 0

    GC.start
    walk(berry_export_path, **lock_params) do |_chunk|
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

  # The locked .berry goes through the real age, which a machine may not have.
  def need_age
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?
  end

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
  def walk(path, **more, &block)
    proof = passkey_proof
    env = Rack::MockRequest.env_for("http://www.example.com#{path}",
                                    method: "POST",
                                    params: { credential: proof }.merge(more),
                                    "HTTP_COOKIE" => session_cookie)
    status, _headers, body = Rails.application.call(env)

    assert_equal 200, status, "the export should have been served"
    body.each(&block)
  ensure
    body.close if body.respond_to?(:close)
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
