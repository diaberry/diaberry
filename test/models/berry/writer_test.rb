require "test_helper"

class Berry::WriterTest < ActiveSupport::TestCase
  GOLDEN = Rails.root.join("test/fixtures/files/berry/golden.jsonl")

  # Set UPDATE_GOLDEN=1 to write the file again, then read the diff: the file
  # is the format, and it is checked in so that a change to it is a change a
  # person can see (SPEC §8.12).
  test "a small diary comes out as exactly the file that is checked in" do
    travel_to Time.utc(2026, 9, 30, 12) do
      build_a_small_diary
      lines = written_text.lines

      header = JSON.parse(lines.first)
      assert_equal({ "t" => "berry", "format" => 1, "app" => "Diaberry #{Diaberry::VERSION}",
                     "made_at" => "2026-09-30T12:00:00Z", "schema" => Berry.schema_version }, header)

      body = lines.drop(1).join
      if ENV["UPDATE_GOLDEN"]
        FileUtils.mkdir_p(GOLDEN.dirname)
        GOLDEN.write(body)
      end
      assert_equal GOLDEN.read, body
    end
  end

  # The golden file is the format in examples, so a type added to the registry
  # without a line in it is a type nobody has looked at.
  test "the golden file has a line of every type the format has" do
    types = GOLDEN.readlines.map { JSON.parse(it)["t"] }.uniq - [ "end" ]

    assert_equal Berry::RECORDS.map(&:type), types
  end

  test "the brand is in the gzip header as well as in the first line" do
    build_a_small_diary
    io = StringIO.new
    Berry::Writer.new(user: User.sole_user, io: io, now: Time.utc(2026, 9, 30, 12)).write

    Zlib::GzipReader.wrap(StringIO.new(io.string)) do |gzip|
      assert_equal "diaberry.jsonl", gzip.orig_name
      assert_equal "Diaberry .berry file, format 1", gzip.comment
      assert_equal Time.utc(2026, 9, 30, 12), gzip.mtime.utc
    end
    assert_equal "\x1f\x8b".b, io.string.b.byteslice(0, 2)
  end

  test "it starts with a header, ends with a trailer, and the trailer counts every type" do
    build_a_small_diary
    lines = written_text.lines.map { JSON.parse(it) }

    assert_equal "berry", lines.first["t"]
    assert_equal "end", lines.last["t"]
    assert_equal Berry::RECORDS.map(&:type), lines.last["counts"].keys, "every type, zeros included"
    assert_equal lines[1...-1].map { it["t"] }.tally, lines.last["counts"].reject { |_, count| count.zero? }
    assert_equal 1, lines.last["counts"]["pattern_mute"]
  end

  test "the records come in the order the format lists them" do
    build_a_small_diary
    types = written_text.lines.map { JSON.parse(it)["t"] }.chunk_while { |a, b| a == b }.map(&:first)

    assert_equal Berry::RECORDS.map(&:type).select { types.include?(it) }, types - %w[ berry end ]
  end

  test "the text is the person's own, and the keys stay behind" do
    user = build_a_small_diary
    text = written_text

    assert_includes text, "Mia Molvik"
    assert_includes text, "Ask about the night lows"
    [ "hunter2secret", "mia-cgm.example.com", "Mum", "shares", user.webauthn_id, "Test device" ].each do |secret|
      assert_not_includes text, secret
    end
    types = text.lines.map { JSON.parse(it)["t"] }
    assert_empty types & %w[ passkey device share reveal_link upload_credential nightscout_connection ]
  end

  test "the account's own doors are not in the profile" do
    build_a_small_diary
    profile = written_text.lines.map { JSON.parse(it) }.find { it["t"] == "profile" }

    assert_empty %w[ aid_app source_mode webauthn_id recovery_nonce authenticated_at setup_finished_at id ] & profile.keys
    assert_equal true, profile["count_carbs"]
  end

  test "a machine row carries no day: it is filed again wherever it lands" do
    build_a_small_diary
    machine = written_text.lines.map { JSON.parse(it) }.select { %w[ reading treatment on_board_sample basal_profile ].include?(it["t"]) }

    assert_equal 5, machine.length
    machine.each do |line|
      assert_not line.key?("day"), line["t"]
      assert_not line.key?("id"), line["t"]
      assert_equal "String", line["source_uid"].class.name
    end
  end

  test "glucose is mg/dL whatever unit the person reads in" do
    build_a_small_diary
    User.sole_user.update!(units: "mmol")
    reading = written_text.lines.map { JSON.parse(it) }.find { it["t"] == "reading" }

    assert_equal 118, reading["value_mgdl"]
    assert_not reading.key?("value")
    assert_not reading.key?("unit")
  end

  test "instants keep their microseconds, so writing the file again gives the same file" do
    build_a_small_diary
    lines = written_text.lines.map { JSON.parse(it) }

    assert_equal "2026-09-01T08:30:15.123456Z", lines.find { it["t"] == "tag" }["created_at"]
    assert_equal "2026-09-29T07:45:10.250000Z", lines.find { it["t"] == "treatment" }["occurred_at"]
  end

  test "Therapy text travels as the exact string, keys in the order they were written" do
    build_a_small_diary
    setting = written_text.lines.map { JSON.parse(it) }.find { it["t"] == "therapy_setting" }

    assert_equal '{"val":3,"on":true}', setting["value"]
  end

  test "a photo whose file is gone is left out, and the rest of the diary is not" do
    user = build_a_small_diary
    user.avatar.blob.service.delete(user.avatar.blob.key)
    lines = written_text.lines.map { JSON.parse(it) }

    assert_equal 0, lines.last["counts"]["avatar"]
    assert_equal 1, lines.last["counts"]["profile"]
    assert_equal 2, lines.last["counts"]["reading"]
  end

  test "an account with no photo has no avatar line" do
    build_a_small_diary.avatar.detach

    assert_equal 0, written_text.lines.map { JSON.parse(it) }.last["counts"]["avatar"]
  end

  # Batches of five thousand: a file bigger than one has to come out whole, and
  # in the order the cursor says, without a row twice or missing.
  test "more rows than one batch come out once each, oldest first" do
    build_a_small_diary
    day = Date.new(2026, 8, 1)
    midnight = day.in_time_zone("UTC")
    GlucoseReading.insert_all(Array.new(Berry::BATCH * 2 + 17) do |i|
      { measured_at: midnight + i.minutes, value_mgdl: 100, source_uid: "bulk-#{i}", day: day }
    end)

    readings = written_text.lines.map { JSON.parse(it) }.select { it["t"] == "reading" }

    assert_equal GlucoseReading.count, readings.length
    assert_equal readings.map { it["measured_at"] }, readings.map { it["measured_at"] }.sort
    assert_equal readings.length, readings.map { it["source_uid"] }.uniq.length
  end

  test "it writes through anything that answers write, in more than one piece" do
    build_a_small_diary
    day = Date.new(2026, 8, 1)
    GlucoseReading.insert_all(Array.new(3_000) do |i|
      { measured_at: day.in_time_zone("UTC") + i.minutes, value_mgdl: 90 + i % 60, source_uid: "spread-#{i}", day: day }
    end)
    pieces = []
    Berry::Writer.new(user: User.sole_user, io: Berry::Sink.new(pieces)).write

    assert_operator pieces.length, :>, 1, "a stream, not one string"
    assert pieces.none?(&:empty?), "an empty chunk would end a chunked response"
    assert_operator pieces.map(&:bytesize).max, :<, 64 * 1024
  end

  private

  def written_text
    io = StringIO.new
    Berry::Writer.new(user: User.sole_user, io: io, now: Time.current).write
    Zlib::GzipReader.wrap(StringIO.new(io.string), external_encoding: Encoding::UTF_8, &:read)
  end
end
