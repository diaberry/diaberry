require "test_helper"

# A label in the export is plain text (Export::Label). Every picture below is a
# \u escape, so this file holds none itself.
class Export::LabelTest < ActiveSupport::TestCase
  test "a picture in front of a name goes, and so does the space it leaves" do
    assert_equal "Sleep", Export::Label.plain("\u{1F319} Sleep")
    assert_equal "Pre-meal", Export::Label.plain("Pre-meal \u{1F37D}\u{FE0F}")
    assert_equal "A B", Export::Label.plain("A \u{1F319} B")
  end

  test "a whole picture goes: joined figures, skin tones, flags and keycaps" do
    assert_equal "Run", Export::Label.plain("\u{1F3C3}\u{200D}\u{2642}\u{FE0F} Run")
    assert_equal "ok", Export::Label.plain("\u{1F44D}\u{1F3FD} ok")
    assert_equal "Oslo", Export::Label.plain("\u{1F1F3}\u{1F1F4} Oslo")
    assert_equal "first", Export::Label.plain("1\u{FE0F}\u{20E3} first")
    assert_equal "Boost", Export::Label.plain("\u{26A1} Boost")
    assert_equal "x", Export::Label.plain("\u2764\u{FE0F} x")
  end

  test "a name that was only a picture is empty" do
    assert_equal "", Export::Label.plain("\u{1F319}")
  end

  test "accents, other alphabets and a joiner inside a word are not pictures" do
    [ "Ø Æ å ü", "日本語", "क्‍ष" ].each do |text|
      assert_equal text, Export::Label.plain(text)
    end
  end

  test "digits, hash and star, the trade marks and arrows are left alone" do
    [ "50% 1 2 3 #4 *5", "Insulin® 5™", "Basal ↔ Bolus", "©" ].each do |text|
      assert_equal text, Export::Label.plain(text)
    end
  end

  test "text with no picture comes back exactly as it was, spaces and all" do
    assert_equal "  two  spaces ", Export::Label.plain("  two  spaces ")
    assert_equal "\tTabbed", Export::Label.plain("\tTabbed"), "the formula guard still sees the tab"
    assert_nil Export::Label.plain(nil)
  end
end
