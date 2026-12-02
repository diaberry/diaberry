require "test_helper"

# The check pass (SPEC §8.12.5): a file is read once, start to end, and either
# its contents are told or it is refused. It never writes, and what it refuses
# is what the database would have turned away after half of it was in.
class Berry::CheckTest < ActiveSupport::TestCase
  GOLDEN = Rails.root.join("test/fixtures/files/berry/golden.jsonl")

  setup do
    build_a_small_diary
    @lines = written_berry_lines
  end

  def check(lines, layers: 1, **limits) = Berry::Check.call(berry_source(lines, layers: layers), **limits)

  # The first record of a type, to be changed.
  def first(lines, type) = lines.find { it["t"] == type }

  def line_of(lines, record) = lines.index { it.equal?(record) } + 1

  def table_counts
    connection = ActiveRecord::Base.connection
    connection.tables.to_h { [ it, connection.select_value("SELECT COUNT(*) FROM #{connection.quote_table_name(it)}") ] }
  end

  def assert_nothing_written
    before = table_counts
    yield.tap { assert_equal before, table_counts }
  end

  def assert_refused(reason, lines, type: nil, line: nil, **options)
    error = assert_nothing_written { assert_raises(Berry::Refused) { check(lines, **options) } }
    assert_equal reason, error.reason, "#{error.where}"
    assert_equal type, error.type if type
    assert_equal line, error.line if line
    error
  end

  # ---- what a good file says -------------------------------------------

  test "a file the writer made passes, and the counts are the trailer's" do
    summary = assert_nothing_written { check(@lines) }

    assert_equal @lines.last["counts"], summary.counts
    assert_equal Berry::RECORDS.map(&:type), summary.counts.keys
    assert_equal 0, summary.skipped
    assert_equal 1, summary.format
    assert_equal "Diaberry #{Diaberry::VERSION}", summary.app
    assert_equal @lines.first["schema"], summary.schema
    assert_kind_of Time, summary.made_at
  end

  test "the file that is checked in passes too, under a header of its own" do
    golden = GOLDEN.readlines.map { JSON.parse(it) }
    summary = check([ @lines.first ] + golden)

    assert_equal golden.last["counts"], summary.counts
  end

  test "the summary says what the wizard needs: the days the readings cover, the profile, the home" do
    summary = check(@lines)

    assert_equal Time.utc(2026, 9, 28, 22), summary.first_reading_at
    assert_equal Time.utc(2026, 9, 29, 7, 55), summary.last_reading_at
    assert_equal Date.new(2026, 9, 28)..Date.new(2026, 9, 29), summary.span
    assert_equal 2, summary.readings
    assert_equal "Mia Molvik", summary.profile["name"]
    assert_equal Date.new(2001, 3, 14), summary.profile["date_of_birth"]
    assert_equal "mmol", summary.profile["units"]
    assert_equal({ "zone" => "Europe/Oslo", "city" => "Oslo" }, summary.home)
    assert_not summary.profile.key?("aid_app"), "never the account's doors"
  end

  test "the current home is the latest one, the first having no start" do
    zones = @lines.select { it["t"] == "zone_period" }
    zones.first["starts_at"] = "2020-01-01T00:00:00.000000Z"
    @lines.insert(@lines.index(zones.last) + 1,
                  zones.first.merge("id" => 3, "city" => "Bergen", "zone" => "Europe/Oslo", "starts_at" => "2026-01-01T00:00:00.000000Z"))
    @lines.last["counts"]["zone_period"] = 3

    assert_equal "Bergen", check(@lines).home["city"]
  end

  test "a summary is small and survives a cookie" do
    summary = check(@lines)
    round_trip = Berry::Summary.from_h(JSON.parse(JSON.generate(summary.to_h)))

    assert_operator JSON.generate(summary.to_h).bytesize, :<, 2.kilobytes
    assert_equal summary, round_trip
  end

  test "a file with no readings has no span" do
    @lines.reject! { it["t"] == "reading" }
    @lines.last["counts"]["reading"] = 0

    assert_nil check(@lines).span
  end

  test "it reads a path as well as an open file" do
    Tempfile.create([ "diaberry", ".berry" ], binmode: true) do |file|
      file.write(berry_source(@lines).string)
      file.flush

      assert_equal 1, Berry::Check.call(file.path).counts["profile"]
    end
  end

  test "a file with a wrapper on it still passes: none, or one too many" do
    [ 0, 2 ].each { assert_equal 1, check(@lines, layers: it).counts["profile"], "#{it} layers" }
    assert_equal :not_a_berry, assert_raises(Berry::Refused) { check(@lines, layers: 3) }.reason
  end

  test "the order of the records between the header and the trailer does not matter" do
    shuffled = [ @lines.first ] + @lines[1...-1].reverse + [ @lines.last ]

    assert_equal @lines.last["counts"], check(shuffled).counts, "a day tag before its tag is still a day tag"
  end

  # ---- what it ignores and what it fills in -----------------------------

  test "a record of a kind it does not know is skipped and counted, never read" do
    @lines.insert(2, { "t" => "hologram", "x" => 1 })
    @lines.insert(3, { "t" => "hologram", "x" => 2 })

    summary = check(@lines)
    assert_equal 2, summary.skipped
    assert_equal @lines.last["counts"], summary.counts
  end

  # T18: there is no type for a follower or a key, so a file cannot make one.
  test "a hand-edited file cannot create a follower, a credential, an app or a connection" do
    %w[ share reveal_link upload_credential nightscout_connection passkey device ].each do |type|
      @lines.insert(2, { "t" => type, "token" => "abc", "url" => "https://example.com", "aid_app" => "trio" })
    end
    @lines[1]["aid_app"] = "trio"
    @lines[1]["source_mode"] = "default"

    summary = assert_nothing_written { check(@lines) }
    assert_equal 6, summary.skipped
    assert_not summary.profile.key?("aid_app")
    assert_not summary.profile.key?("source_mode")
  end

  test "a field it does not know is ignored, and is not in what it reads" do
    first(@lines, "tag")["colour"] = "teal"
    tag = Berry::BY_TYPE["tag"].coerce(first(@lines, "tag"))

    assert check(@lines)
    assert_equal %i[ id name position created_at updated_at ], tag.keys
  end

  test "a field it is not given takes the column's default" do
    question = first(@lines, "question").except("done", "position", "created_at", "updated_at")
    coerced = Berry::BY_TYPE["question"].coerce(question, now: Time.utc(2026, 10, 1))

    assert_equal false, coerced[:done]
    assert_equal 0, coerced[:position]
    assert_equal Time.utc(2026, 10, 1), coerced[:created_at]
    assert_equal Time.utc(2026, 10, 1), coerced[:updated_at]
  end

  test "null is fine where the table allows it, and a number given as a whole number is a float" do
    first(@lines, "treatment").merge!("insulin" => 4, "carbs" => nil)
    coerced = Berry::BY_TYPE["treatment"].coerce(first(@lines, "treatment"))

    assert_equal 4.0, coerced[:insulin]
    assert_instance_of Float, coerced[:insulin]
    assert_nil coerced[:carbs]
  end

  test "instants come out as UTC times, whatever offset they were written with" do
    first(@lines, "treatment")["occurred_at"] = "2026-09-29T09:45:10.250000+02:00"

    assert_equal Time.utc(2026, 9, 29, 7, 45, 10, 250_000),
                 Berry::BY_TYPE["treatment"].coerce(first(@lines, "treatment"))[:occurred_at]
  end

  # ---- hostile files ---------------------------------------------------

  def self.hostile(name, reason, type: nil, &change)
    test "refused, and nothing written: #{name}" do
      lines = @lines.deep_dup
      instance_exec(lines, &change)
      assert_refused(reason, lines, type: type)
    end
  end

  # What the database's CHECK constraints would turn away after half was in.
  hostile("a treatment kind the database would refuse", :invalid, type: "treatment") { first(it, "treatment")["kind"] = "teleport" }
  hostile("an experiment window", :invalid, type: "experiment") { first(it, "experiment")["window"] = "weekends" }
  hostile("an experiment length", :invalid, type: "experiment") { first(it, "experiment")["days"] = 10 }
  hostile("an experiment state", :invalid, type: "experiment") { first(it, "experiment")["state"] = "paused" }
  hostile("an experiment verdict", :invalid, type: "experiment") { first(it, "experiment")["verdict"] = "great" }
  hostile("a Therapy setting state", :invalid, type: "therapy_setting") { first(it, "therapy_setting")["state"] = "maybe" }
  hostile("a Therapy sheet's app", :invalid, type: "therapy_sheet") { first(it, "therapy_sheet")["aid_app"] = "other" }
  hostile("a Therapy preset kind", :invalid, type: "therapy_preset") { first(it, "therapy_preset")["kind"] = "macro" }
  hostile("a Therapy change kind", :invalid, type: "therapy_change") { first(it, "therapy_change")["kind"] = "erased" }
  hostile("a zone kind", :invalid, type: "zone_period") { first(it, "zone_period")["kind"] = "holiday" }
  hostile("a unit that is neither", :invalid, type: "profile") { first(it, "profile")["units"] = "stones" }
  hostile("a clock that is neither", :invalid, type: "profile") { first(it, "profile")["clock"] = "25h" }

  # What the types are.
  hostile("an id that is text", :invalid, type: "tag") { first(it, "tag")["id"] = "1" }
  hostile("an id that is not whole", :invalid, type: "tag") { first(it, "tag")["id"] = 1.5 }
  hostile("an integer past what the database holds", :invalid, type: "reading") { first(it, "reading")["value_mgdl"] = 2**70 }
  hostile("a glucose that is not whole", :invalid, type: "reading") { first(it, "reading")["value_mgdl"] = 6.7 }
  # JSON cannot say it, but a hand-written 1e999 is read as infinity.
  hostile("a float that is not finite", :invalid, type: "on_board_sample") do
    row = first(it, "on_board_sample")
    it[it.index(row)] = JSON.generate(row.merge("iob" => 0)).sub('"iob":0', '"iob":1e999')
  end
  hostile("a time that is not a time", :invalid, type: "treatment") { first(it, "treatment")["occurred_at"] = "yesterday" }
  hostile("a time with no zone", :invalid, type: "treatment") { first(it, "treatment")["occurred_at"] = "2026-09-29T07:45:10" }
  hostile("a date that is not a day", :invalid, type: "day_tag") { first(it, "day_tag")["day"] = "2026-02-30" }
  hostile("a boolean that is text", :invalid, type: "treatment") { first(it, "treatment")["automatic"] = "false" }
  hostile("text that is a number", :invalid, type: "question") { first(it, "question")["text"] = 42 }
  hostile("null where the table forbids it", :invalid, type: "treatment") { first(it, "treatment")["kind"] = nil }
  hostile("a required field left out", :invalid, type: "reading") { first(it, "reading").delete("source_uid") }
  hostile("an authored row without its id", :invalid, type: "question") { first(it, "question").delete("id") }

  # What the profile has to be.
  hostile("a profile with no name", :invalid, type: "profile") { first(it, "profile")["name"] = "" }
  hostile("a range that makes no sense", :invalid, type: "profile") { first(it, "profile")["low_mgdl"] = 500.0 }
  hostile("a date of birth in the future", :invalid, type: "profile") { first(it, "profile")["date_of_birth"] = "2999-01-01" }
  hostile("a time zone that does not exist", :invalid, type: "profile") { first(it, "profile")["timezone"] = "Mars/Olympus" }
  hostile("a trip that comes back before it arrives", :invalid, type: "zone_period") do
    trip = it.find { |line| line["t"] == "zone_period" && line["kind"] == "trip" }
    trip["ends_at"] = "2026-08-01T00:00:00.000000Z"
  end
  hostile("a home in a zone that does not exist", :invalid, type: "zone_period") { first(it, "zone_period")["zone"] = "Nowhere/Town" }
  hostile("a photo that is not base64", :invalid, type: "avatar") { first(it, "avatar")["data"] = "not base64!!" }
  hostile("a photo that is not an image", :invalid, type: "avatar") { first(it, "avatar")["content_type"] = "text/html" }
  # An image the page cannot draw: asking for its variant raises, on every page it is on.
  hostile("a photo that is an SVG", :invalid, type: "avatar") { first(it, "avatar")["content_type"] = "image/svg+xml" }

  # What a table that is written again whole insists on.
  hostile("two rows with one id", :invalid, type: "tag") { it.insert(it.index(first(it, "tag")) + 1, first(it, "tag").dup) }
  hostile("two tags that differ only in case", :invalid, type: "tag") do
    it.insert(it.index(first(it, "tag")) + 1, first(it, "tag").merge("id" => 99, "name" => "SICK"))
  end
  hostile("the same day tagged with the same tag twice", :invalid, type: "day_tag") do
    it.insert(it.index(first(it, "day_tag")) + 1, first(it, "day_tag").merge("id" => 99))
  end
  hostile("two Therapy sheets for one app", :invalid, type: "therapy_sheet") do
    it.insert(it.index(first(it, "therapy_sheet")) + 1, first(it, "therapy_sheet").merge("id" => 99))
  end
  hostile("a day tag for a tag that is not there", :invalid, type: "day_tag") { first(it, "day_tag")["tag_id"] = 999 }
  hostile("a Therapy setting under a preset that is not there", :invalid, type: "therapy_setting") do
    it.find { |line| line["t"] == "therapy_setting" && line["therapy_preset_id"] }["therapy_preset_id"] = 999
  end
  hostile("a Therapy change under a sheet that is not there", :invalid, type: "therapy_change") { first(it, "therapy_change")["therapy_sheet_id"] = 999 }
  hostile("two profiles", :invalid, type: "profile") { it.insert(2, first(it, "profile").dup) }
  hostile("two photos", :invalid, type: "avatar") { it.insert(3, first(it, "avatar").dup) }

  # The file itself.
  hostile("no header record", :not_a_berry) { it.shift }
  hostile("a header that is not one", :not_a_berry) { it.first["t"] = "profile" }
  hostile("a format that is not a number", :not_a_berry) { it.first["format"] = "1" }
  hostile("a format that is zero", :not_a_berry) { it.first["format"] = 0 }
  hostile("a format from a newer Diaberry", :newer) { it.first["format"] = 2 }
  hostile("no trailer", :damaged) { it.pop }
  hostile("a trailer that is not counts", :damaged) { it.last["counts"] = "many" }
  hostile("a count that is not a number", :damaged) { it.last["counts"]["reading"] = "2" }
  hostile("a count that is too many", :damaged, type: "reading") { it.last["counts"]["reading"] += 1 }
  hostile("a count that is too few", :damaged, type: "treatment") { it.last["counts"]["treatment"] = 0 }
  hostile("a record the trailer does not count", :damaged, type: "tag") { it.last["counts"].delete("tag") }
  hostile("a record after the trailer", :damaged) { it.push(first(it, "tag").dup) }
  hostile("a second header", :damaged) { it.insert(2, it.first.dup) }
  hostile("a record with no type", :damaged) { it.insert(2, { "x" => 1 }) }
  hostile("a record whose type is a number", :damaged) { it.insert(2, { "t" => 7 }) }
  hostile("no profile", :damaged) do
    it.reject! { |line| line["t"] == "profile" }
    it.last["counts"]["profile"] = 0
  end

  # ---- what the reader gets to it as raw text ---------------------------

  test "a value that is not JSON says which line" do
    lines = @lines.deep_dup
    lines[4] = '{"t":"reading","source_uid":"x","value_mgdl":NaN}'

    assert_refused :damaged, lines, line: 5
  end

  test "nesting deeper than anything here is refused" do
    lines = @lines.deep_dup
    lines[4] = %({"t":"treatment","raw":#{'[' * 50}#{']' * 50}})

    assert_refused :damaged, lines, line: 5
  end

  test "a file that is only a header is not whole" do
    assert_refused :damaged, [ @lines.first ]
  end

  test "a file with nothing in it is not a berry" do
    assert_refused :not_a_berry, []
    assert_equal :not_a_berry, assert_raises(Berry::Refused) { Berry::Check.call(StringIO.new("")) }.reason
  end

  test "something that is not a berry at all says so on its first line" do
    error = assert_raises(Berry::Refused) { Berry::Check.call(StringIO.new("date,time,glucose\n2026-09-01,07:30,6.7\n")) }

    assert_equal [ :not_a_berry, 1 ], [ error.reason, error.line ]
  end

  test "a cut-off gzip is damaged" do
    whole = berry_source(@lines).string

    assert_equal :damaged, assert_raises(Berry::Refused) { Berry::Check.call(StringIO.new(whole.byteslice(0, whole.bytesize / 2))) }.reason
  end

  test "a bomb is stopped at the cap it is given" do
    bomb = [ @lines.first ] + Array.new(100_000) { { "t" => "hologram", "pad" => "x" * 20 } }

    assert_equal :too_large, assert_raises(Berry::Refused) { check(bomb, max_inflated: 100_000) }.reason
  end

  test "a line longer than the cap is refused" do
    lines = @lines.deep_dup
    first(lines, "question")["text"] = "a" * 5_000

    assert_refused :too_large, lines, max_line: 1_000
  end

  # ---- what a refusal says ---------------------------------------------

  test "a refusal names a kind of record and a line, and never anything the file said" do
    lines = @lines.deep_dup
    treatment = first(lines, "treatment")
    treatment["kind"] = "SECRET-MARKER-FROM-THE-FILE"
    treatment["label"] = "SECRET-LABEL"
    number = line_of(lines, treatment)

    error = assert_refused(:invalid, lines, type: "treatment", line: number)

    assert_equal :kind, error.detail, "a column of ours, not a word of the file's"
    [ error.message, error.where, error.detail.to_s, error.inspect ].each do |text|
      assert_no_match(/SECRET/, text)
    end
    assert_equal "This backup has something Diaberry cannot use in it (treatment, line #{number}).", error.message
  end

  test "each reason is a plain sentence, with no dash in it" do
    Berry::Refused::REASONS.each do |reason|
      message = Berry::Refused.new(reason, type: "on_board_sample", line: 12).message

      assert_not_includes message, "translation missing", reason
      assert_no_match(/[—–]/, message, reason)
      assert_operator message.length, :<, 120, reason
    end
    assert_includes Berry::Refused.new(:newer).message, "Update Diaberry"
  end

  test "an unknown reason is a mistake in the code, not a message" do
    assert_raises(ArgumentError) { Berry::Refused.new(:whatever) }
  end

  # ---- rake ------------------------------------------------------------

  test "berry:check says what is in a file, and writes nothing" do
    load_the_task
    Tempfile.create([ "diaberry", ".berry" ], binmode: true) do |file|
      file.write(berry_source(@lines).string)
      file.flush

      output = assert_nothing_written { run_rake("berry:check", FILE: file.path) }
      assert_match(/A Diaberry backup, format 1/, output)
      assert_match(/reading\s+2/, output)
      assert_match(/2026-09-28 to 2026-09-29/, output)
    end
  end

  test "berry:check refuses a file with the reason, the kind of record and the line" do
    load_the_task
    @lines.find { it["t"] == "treatment" }["kind"] = "teleport"
    Tempfile.create([ "diaberry", ".berry" ], binmode: true) do |file|
      file.write(berry_source(@lines).string)
      file.flush

      error = assert_raises(SystemExit) { run_rake("berry:check", FILE: file.path) }
      assert_not error.success?
    end
  end

  private

  def load_the_task
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("berry:check")
  end

  def run_rake(task, **env)
    previous = env.keys.to_h { [ it.to_s, ENV[it.to_s] ] }
    env.each { |key, value| ENV[key.to_s] = value }
    out, = capture_io do
      Rake::Task[task].reenable
      Rake::Task[task].invoke
    end
    out
  ensure
    previous.each { |key, value| ENV[key] = value }
  end
end
