require "test_helper"

# The copy laws, asserted (SPEC §9). Every sentence the Patterns tab says lives
# under `patterns.*` in `en.yml`, and this test reads that subtree and nothing
# else: a string built in Ruby is a string the law cannot see, which is the
# whole reason the strings were moved.
#
# The period was harder. The person was not worse. Nothing here grades anyone,
# and the words that do are named below.
class Insights::CopyLawsTest < ActiveSupport::TestCase
  FORBIDDEN = [
    /\bworse\b/i, /\bbad\b/i, /\bpoor\b/i, /\bfailure\b/i, /\bover-?correct/i, /\bover-?treat/i,
    /\bfighting\b/i, /\btook over\b/i, /\bmissed\b/i, /\bforgot\b/i, /\bshould\b/i,
    /\bcompliance\b/i, /\bcontrol\b/i
  ].freeze

  # Every leaf string under `patterns.*`, keyed by its full dotted path so a
  # failure names the string to fix rather than the offending word alone.
  def leaves(node = I18n.t("patterns"), prefix = "patterns")
    case node
    when Hash then node.flat_map { |key, value| leaves(value, "#{prefix}.#{key}") }
    when Array then node.each_with_index.flat_map { |value, i| leaves(value, "#{prefix}[#{i}]") }
    when String then [ [ prefix, node ] ]
    else []
    end
  end

  test "there are strings to check" do
    assert_operator leaves.length, :>, 20, "patterns.* is empty: the law has nothing to read"
  end

  test "no string grades the person" do
    leaves.each do |key, string|
      FORBIDDEN.each do |word|
        assert_no_match word, string, "#{key} says something the copy laws forbid"
      end
    end
  end

  test "no string carries an em dash" do
    leaves.each do |key, string|
      assert_not_includes string, "—", "#{key} has an em dash: the UI has one dash and it is not here"
    end
  end

  def one_sentence?(string) = string.count(".?!") == 1 && string.match?(/[.?!]\z/)

  test "every rule title is one sentence, and it ends there" do
    # The rule strings move under `patterns.rules` in the task that rewrites
    # them; until they do, the two fixtures are what keeps the rule honest.
    assert one_sentence?("Four nights this fortnight you went under %{low}.")
    assert_not one_sentence?("Lows on four days. Most often overnight.")
    assert_not one_sentence?("Fridays are your hardest day")

    leaves(I18n.t("patterns.rules", default: {}), "patterns.rules")
      .select { |key, _| key.end_with?(".title", ".title_fallback") }
      .each { |key, string| assert one_sentence?(string), "#{key} is not one sentence" }
  end

  # Placeholders are left in place and read as text, so a variable cannot be
  # named for a word the law forbids and slip through as punctuation.
  test "a forbidden word inside a placeholder is still a forbidden word" do
    assert_match FORBIDDEN.first, "%{worse}"
  end
end
