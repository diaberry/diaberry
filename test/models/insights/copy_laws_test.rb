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

  # What Diaberry is not (`notices.*`, SPEC §9) is read by the same law. The
  # sentence everybody reaches for, "you should talk to your care team", is
  # exactly the one it forbids, and the notices are the place a person reads
  # most carefully.
  def notices = leaves(I18n.t("notices"), "notices")

  test "the notices are there to be read" do
    assert_equal %w[notices.health notices.names notices.setup], notices.map(&:first).sort
  end

  test "no notice grades the person or tells them what they should do" do
    notices.each do |key, string|
      FORBIDDEN.each do |word|
        assert_no_match word, string, "#{key} says something the copy laws forbid"
      end
    end
  end

  test "no notice carries an em dash" do
    notices.each do |key, string|
      assert_not_includes string, "—", "#{key} has an em dash: the UI has one dash and it is not here"
    end
  end

  # The README says the same words by hand, and a notice that drifts from it is
  # two different promises.
  test "the README carries the health and names notices word for word" do
    readme = Rails.root.join("README.md").read.gsub(/^> ?/, "").squish
    %w[notices.health notices.names].each do |key|
      assert_includes readme, I18n.t(key).squish, "README.md no longer says #{key}"
    end
  end

  def one_sentence?(string) = string.count(".?!") == 1 && string.match?(/[.?!]\z/)

  test "every rule title is one sentence, and it ends there" do
    # The rule strings move under `patterns.rules` in the task that rewrites
    # them; until they do, the two fixtures are what keeps the rule honest.
    assert one_sentence?("Four nights in these two weeks you went under %{low}.")
    assert_not one_sentence?("Lows on four days. Most often overnight.")
    assert_not one_sentence?("Fridays are your hardest day")

    # `.title.one` / `.title.other` too: a title that has to agree with its own
    # count is two strings, and both of them are titles.
    leaves(I18n.t("patterns.rules", default: {}), "patterns.rules")
      .select { |key, _| key.match?(/\.title(_fallback|_some)?(\.(one|other))?\z/) }
      .each { |key, string| assert one_sentence?(string), "#{key} is not one sentence" }
  end

  # "One days were fully covered." shipped for a fortnight. A counterweight that
  # interpolates its own count has to agree with it, and the only way to do that
  # in one string is not to have one — unless the string pluralises its noun
  # itself, which is what a `%{noun}` in it means.
  test "a counterweight that counts agrees with its count" do
    I18n.t("patterns.rules").each do |rule, strings|
      counter = strings[:counter]
      next if counter.nil?

      if counter.is_a?(Hash)
        assert counter.key?(:one) && counter.key?(:other),
               "patterns.rules.#{rule}.counter needs both one and other"
        next
      end

      next unless counter.include?("%{m}")
      assert counter.include?("%{noun}"),
             "patterns.rules.#{rule}.counter interpolates a count it cannot agree with"
    end
  end

  # Placeholders are left in place and read as text, so a variable cannot be
  # named for a word the law forbids and slip through as punctuation.
  test "a forbidden word inside a placeholder is still a forbidden word" do
    assert_match FORBIDDEN.first, "%{worse}"
  end
end
