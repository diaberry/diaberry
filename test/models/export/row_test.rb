require "test_helper"
require "csv"

# One line of the export, judged by a real CSV parser: the app writes its own
# quoting (Ruby 3.4 no longer ships the csv gem), so nothing here trusts it.
class Export::RowTest < ActiveSupport::TestCase
  # The row separator is named, not guessed: a quoted cell may hold \r\n itself.
  def round_trip(*cells) = CSV.parse_line(Export::Row.line(cells), row_sep: "\n")

  test "a line is its cells, comma separated, and ends in a newline" do
    assert_equal "a,b,c\n", Export::Row.line(%w[ a b c ])
  end

  test "text with a comma, a quote and a line break survives a real parser" do
    tricky = [ %(Meal, "big" one), "two\nlines", "carriage\r\nreturn", %("), "," ]

    assert_equal tricky, round_trip(*tricky)
  end

  test "accents and other alphabets pass through untouched" do
    assert_equal [ "Frühstück", "Ø", "日本語" ], round_trip("Frühstück", "Ø", "日本語")
  end

  test "nothing is an empty cell and a boolean is its word" do
    assert_equal [ nil, "true", "false" ], round_trip(nil, true, false)
    assert_equal ",true,false\n", Export::Row.line([ nil, true, false ])
  end

  test "numbers read plainly, and a negative one is not text" do
    assert_equal "6,0.35,-60,0,110,1.2\n", Export::Row.line([ 6.0, 0.35, -60.0, 0.0, 110.0, 1.2 ])
    assert_equal "0.3\n", Export::Row.line([ 0.1 + 0.2 ])
    assert_equal "-4\n", Export::Row.line([ -4 ])
    assert_equal "\n", Export::Row.line([ Float::NAN ]), "not a number is not a value"
  end

  # The OWASP list: a spreadsheet runs a cell that begins with any of these.
  [ "=", "+", "-", "@", "\t", "\r" ].each do |lead|
    test "text starting with #{lead.inspect} is written as text, not as a formula" do
      label = "#{lead}HYPERLINK(\"http://example.com\",\"x\")"

      cell = round_trip(label).first

      assert_equal "'#{label}", cell
    end
  end

  test "text that merely contains those characters is left alone" do
    assert_equal [ "a=b", "1+1", "x-y", "me@home" ], round_trip("a=b", "1+1", "x-y", "me@home")
  end

  test "a formula-looking label that also needs quotes is guarded and quoted" do
    assert_equal [ %('=A1, "x") ], round_trip(%(=A1, "x"))
  end
end
