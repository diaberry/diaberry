require "test_helper"

class PatternsHelperTest < ActionView::TestCase
  NBSP = " ".freeze

  test "the time in the card's headline is bound so it cannot break inside itself" do
    {
      "About the same as the 2 weeks before, in range about 17 and a half hours a day." =>
        "About the same as the 2 weeks before, in range about#{NBSP}17#{NBSP}and#{NBSP}a#{NBSP}half#{NBSP}hours a day.",
      "More time in range than the month before, about 40 minutes more each day." =>
        "More time in range than the month before, about#{NBSP}40#{NBSP}minutes more each day.",
      "Less time in range than the 2 weeks before, about two hours a day more above range." =>
        "Less time in range than the 2 weeks before, about#{NBSP}two#{NBSP}hours a day more above range."
    }.each { |plain, bound| assert_equal bound, tldr_headline(plain) }
  end

  test "every stretch of time the card can write is bound whole" do
    [ 30, 44, 45, 60, 74, 75, 90, 104, 105, 120, 150, 14.4 * 65, 14.4 * 100 ].each do |minutes|
      phrase = Insights::Words.duration(minutes)
      assert_equal phrase.tr(" ", NBSP), tldr_headline(phrase), phrase
    end
  end

  test "an hour and an hour and a half are bound whole too" do
    {
      "More time in range than the 2 weeks before, about an hour more each day." =>
        "More time in range than the 2 weeks before, about#{NBSP}an#{NBSP}hour more each day.",
      "Fewer lows than the month before, about an hour and a half a day less below range." =>
        "Fewer lows than the month before, about#{NBSP}an#{NBSP}hour#{NBSP}and#{NBSP}a#{NBSP}half a day less below range."
    }.each { |plain, bound| assert_equal bound, tldr_headline(plain) }
  end

  test "a headline with no time in it is left alone" do
    text = "Not enough to compare with the 2 weeks before."
    assert_equal text, tldr_headline(text)
  end

  test "the grey line's sentences are boxes joined by a real space" do
    html = tldr_sentences([ "2% of your time was low.", "The usual goal is under 4%." ])

    assert_equal '<span class="s">2% of your time was low.</span> <span class="s">The usual goal is under 4%.</span>',
                 html
    assert_predicate html, :html_safe?
  end

  test "one sentence is one box, and none is nothing" do
    assert_equal '<span class="s">Nothing under 3.9 mmol/L.</span>', tldr_sentences([ "Nothing under 3.9 mmol/L." ])
    assert_equal "", tldr_sentences([])
  end

  test "a sentence is escaped" do
    html = tldr_sentences([ "<b>Rome</b> & back" ])

    assert_equal '<span class="s">&lt;b&gt;Rome&lt;/b&gt; &amp; back</span>', html
  end
end
