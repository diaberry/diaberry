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
  test "five years of readings stream out as a zip in chunks, not one string" do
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

      lines = 0
      Zip::File.open(archive.path) do |zip|
        assert_equal %w[ readings.csv ], zip.entries.map(&:name)
        zip.get_input_stream("readings.csv") { |io| io.each_line { lines += 1 } }
      end

      assert_equal GlucoseReading.count + 1, lines, "a header and every reading"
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

  test "a five-year JSON export is well formed at both ends" do
    first = nil
    last = nil

    walk(json_export_path(span: "all")) do |chunk|
      first ||= chunk
      last = chunk
    end

    assert first.start_with?(%({"exported_at":))
    assert last.end_with?("}"), "the document closes"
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
  end
end
