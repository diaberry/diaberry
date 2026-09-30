require "test_helper"

# The reader trusts nothing it is handed (SPEC §8.12.1, §8.12.5): not the name,
# not the wrapper, not the size, not a line.
class Berry::ReaderTest < ActiveSupport::TestCase
  RECORD = { "t" => "reading", "source_uid" => "sgv-1", "measured_at" => "2026-09-01T00:00:00.000000Z" }.freeze

  def read_all(source, **limits) = Berry::Reader.new(source, **limits).each_line.to_a

  def refusal(source, **limits) = assert_raises(Berry::Refused) { read_all(source, **limits) }

  test "it yields each line's number and its record, nothing else" do
    lines = [ { "t" => "berry", "format" => 1 }, RECORD, { "t" => "end", "counts" => {} } ]

    assert_equal [ [ 1, lines[0] ], [ 2, lines[1] ], [ 3, lines[2] ] ], read_all(berry_source(lines))
  end

  test "a plain file, a gzip and a gzip inside a gzip all read the same" do
    lines = [ { "t" => "berry", "format" => 1 }, RECORD ]
    plain, once, twice = [ 0, 1, 2 ].map { read_all(berry_source(lines, layers: it)) }

    assert_equal 2, plain.length
    assert_equal plain, once
    assert_equal plain, twice
  end

  test "three layers is not something anyone does by accident" do
    assert_equal :not_a_berry, refusal(berry_source([ RECORD ], layers: 3)).reason
  end

  test "the first bytes decide, never the name" do
    Tempfile.create([ "backup", ".txt" ], binmode: true) do |gzipped|
      gzipped.write(berry_source([ RECORD ]).string)
      gzipped.flush
      assert_equal 1, read_all(gzipped.path).length
    end
    Tempfile.create([ "backup", ".berry" ], binmode: true) do |plain|
      plain.write(berry_source([ RECORD ], layers: 0).string)
      plain.flush
      assert_equal 1, read_all(Pathname(plain.path)).length
    end
  end

  test "an IO that was already read is read from the start" do
    source = berry_source([ RECORD ])
    source.read

    assert_equal 1, read_all(source).length
  end

  test "blank lines are skipped but counted, so a number means what it does in an editor" do
    text = "#{JSON.generate(RECORD)}\r\n\r\n   \n#{JSON.generate(RECORD)}"

    assert_equal [ 1, 4 ], read_all(StringIO.new(text)).map(&:first)
  end

  test "a file with nothing in it yields nothing" do
    assert_empty read_all(StringIO.new(""))
    assert_empty read_all(berry_source([], layers: 1))
  end

  test "a line that is not an object, or not JSON, is a refusal with its line number" do
    [ "[1, 2]", "42", "\"text\"", "{not json", "{\"a\": NaN}", "{\"a\": Infinity}" ].each do |bad|
      error = refusal(StringIO.new("#{JSON.generate(RECORD)}\n#{bad}\n"))
      assert_equal [ :damaged, 2 ], [ error.reason, error.line ], bad
    end
  end

  test "a first line that is not a record says it is not a berry" do
    error = refusal(StringIO.new("<html>Not found</html>\n"))

    assert_equal [ :not_a_berry, 1 ], [ error.reason, error.line ]
  end

  test "text that is not UTF-8 is refused, not guessed at" do
    error = refusal(StringIO.new("#{JSON.generate(RECORD)}\n{\"a\":\"\xFF\xFE\"}\n".b))

    assert_equal [ :damaged, 2 ], [ error.reason, error.line ]
  end

  test "nesting past the limit is refused" do
    deep = "#{'[' * 40}#{']' * 40}"

    assert_equal :damaged, refusal(StringIO.new("#{JSON.generate(RECORD)}\n{\"a\":#{deep}}\n")).reason
  end

  # ---- passing over what is not wanted ----------------------------------

  test "lines of a type that was not asked for are passed over without being read" do
    lines = [ '{"t":"berry","format":1}', '{"t":"reading","broken json', JSON.generate(RECORD.merge("t" => "tag")),
              '{"t":"reading","more broken', '{"t":"end","counts":{}}' ]

    read = Berry::Reader.new(berry_source(lines)).each_line(only: %w[ tag ]).to_a

    assert_equal [ 1, 3, 5 ], read.map(&:first), "the numbers are the file's own"
    assert_equal %w[ berry tag end ], read.map { it.last["t"] }, "the header and the trailer are always read"
  end

  test "a line whose type cannot be told from its start is read, never skipped on a guess" do
    lines = [ '{"t":"berry","format":1}', '{"x":1,"t":"reading"}', '{"t":7}', "[1]" ]

    error = assert_raises(Berry::Refused) { Berry::Reader.new(berry_source(lines)).each_line(only: %w[ tag ]).to_a }
    assert_equal [ :damaged, 4 ], [ error.reason, error.line ], "the one that is not an object is still refused"
  end

  test "nothing asked for is nothing but the header and the trailer" do
    lines = [ { "t" => "berry", "format" => 1 }, RECORD, RECORD, { "t" => "end", "counts" => {} } ]

    assert_equal [ 1, 4 ], Berry::Reader.new(berry_source(lines)).each_line(only: []).to_a.map(&:first)
  end

  # ---- size ------------------------------------------------------------

  test "a file over the upload cap is refused before anything is read" do
    assert_equal :too_large, refusal(berry_source([ RECORD ] * 50), max_upload: 100).reason
  end

  # A few hundred KB of a repeated line is a few hundred bytes of gzip.
  test "a stream that inflates past the cap stops the moment it has, not at the end" do
    flood = [ RECORD ] * 200_000
    yielded = 0
    error = assert_raises(Berry::Refused) do
      Berry::Reader.new(berry_source(flood), max_inflated: 200_000).each_line { yielded += 1 }
    end

    assert_equal :too_large, error.reason
    assert_operator yielded, :<, 20_000, "it should have stopped near the cap, not read all 200,000"
  end

  test "the cap counts across every layer, so a bomb inside a wrapper is still one" do
    assert_equal :too_large, refusal(berry_source([ RECORD ] * 100_000, layers: 2), max_inflated: 500_000).reason
  end

  test "a line past the cap is refused, whether or not it ends" do
    long = RECORD.merge("x" => "a" * 10_000)

    assert_equal :too_large, refusal(berry_source([ long ]), max_line: 1_000).reason
    assert_equal :too_large, refusal(StringIO.new("a" * 100_000), max_line: 1_000).reason, "no line break at all"
  end

  test "the photo's line gets a cap of its own, because it is one line of base64" do
    photo = { "t" => "avatar", "data" => "A" * 5_000 }

    assert_equal 1, read_all(berry_source([ photo ]), max_line: 1_000, max_avatar_line: 10_000).length
    assert_equal :too_large, refusal(berry_source([ photo.merge("t" => "reading") ]), max_line: 1_000, max_avatar_line: 10_000).reason
  end

  test "the default cap for the photo is bigger than any photo this app keeps" do
    assert_operator Berry::Reader::MAX_AVATAR_LINE_BYTES, :>, Avatar::MAX_UPLOAD_BYTES
  end

  # ---- damage ----------------------------------------------------------

  test "a gzip cut short is damaged, however far it got" do
    whole = berry_source([ RECORD ] * 5_000).string

    [ 0.9, 0.5, 0.1 ].each do |part|
      error = refusal(StringIO.new(whole.byteslice(0, (whole.bytesize * part).to_i)))
      assert_equal :damaged, error.reason, part
    end
  end

  test "a gzip with bytes changed inside is damaged" do
    whole = berry_source([ RECORD ] * 5_000).string.b
    whole.setbyte(whole.bytesize / 2, whole.getbyte(whole.bytesize / 2) ^ 0xFF)

    assert_equal :damaged, refusal(StringIO.new(whole)).reason
  end

  test "a gzip header with nothing after it is damaged" do
    assert_equal :damaged, refusal(StringIO.new("\x1f\x8b\x08\x00".b)).reason
  end
end
