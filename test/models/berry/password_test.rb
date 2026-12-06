require "test_helper"

# What a backup may be locked with (SPEC §8.12.7). The suggestion is the strong
# one; a person's own has to clear a bar that holds a file that leaves the
# server against someone with all the time they like.
class Berry::PasswordTest < ActiveSupport::TestCase
  test "the suggestion is five groups of four, a hundred bits, from letters that cannot be mistaken" do
    suggestion = Berry::Password.suggest

    assert_match(/\A([a-km-z2-9]{4}-){4}[a-km-z2-9]{4}\z/, suggestion)
    assert_equal 20, suggestion.delete("-").length, "twenty characters at five bits each"
    assert_equal 32, Beacon::ALPHABET.length, "thirty-two symbols, so five bits each"
    assert_no_match(/[l01o]/, suggestion)
  end

  test "suggestions are not repeated" do
    assert_equal 200, Array.new(200) { Berry::Password.suggest }.uniq.length
  end

  test "the suggestion is always accepted as it is" do
    50.times do
      suggestion = Berry::Password.suggest
      assert_nil Berry::Password.problem(suggestion, suggestion)
    end
  end

  test "sixteen characters is the least, whatever they are" do
    assert_equal :too_short, Berry::Password.problem("a1B2c3D4e5F6g7H")
    assert_nil Berry::Password.problem("a1B2c3D4e5F6g7H8")
    assert_nil Berry::Password.problem("four small words go here")
  end

  test "the two boxes must agree, and agreeing is judged on the text and not its spelling" do
    assert_equal :mismatch, Berry::Password.problem("four small words go here", "four small words go her")
    composed = "café au lait, s'il vous plaît"
    assert_nil Berry::Password.problem(composed, composed.unicode_normalize(:nfd))
  end

  test "sixteen of one letter is not a password" do
    assert_equal :too_plain, Berry::Password.problem("a" * 16)
    assert_equal :too_plain, Berry::Password.problem("abababababababab")
  end

  test "a line break would be dropped by age, so it is refused here, where it can be said" do
    assert_equal :line_break, Berry::Password.problem("four small words go here\n")
    assert_equal :line_break, Berry::Password.problem("four small\rwords go here")
  end

  test "there is a most as well" do
    assert_equal :too_long, Berry::Password.problem("pass " * 60)
  end

  test "text that is not text is refused and not raised on" do
    assert_equal :encoding, Berry::Password.problem("caf\xC3 au lait, s'il vous plait".b.force_encoding("UTF-8"))
    assert_equal :encoding, Berry::Password.problem("four small words go here", "caf\xC3".b.force_encoding("UTF-8"))
  end

  test "every problem has a sentence a person can read" do
    %i[mismatch too_short too_long too_plain line_break encoding].each do |problem|
      sentence = Berry::Password.message(problem)
      assert_no_match(/translation missing|%\{/, sentence, problem.to_s)
      assert sentence.end_with?("."), problem.to_s
    end
    assert_includes Berry::Password.message(:too_short), "16"
  end
end
