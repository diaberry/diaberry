require "test_helper"

# The language law (SPEC §9): words nought to twelve in anything a person
# reads as a sentence, digits in a readout. Every one of these is asserted by
# string, because every one of them ends up inside a sentence a person reads.
class Insights::WordsTest < ActiveSupport::TestCase
  W = Insights::Words

  test "nought to twelve are words and thirteen is a number" do
    assert_equal "zero", W.number(0)
    assert_equal "one", W.number(1)
    assert_equal "twelve", W.number(12)
    assert_equal "13", W.number(13)
    assert_equal "40", W.number(40)
  end

  test "capitalising touches the first letter and nothing else" do
    assert_equal "Four nights", W.cap("four nights")
    assert_equal "About the same as before", W.cap("about the same as before")
    assert_equal "", W.cap("")
    assert_equal "13 nights", W.cap("13 nights")
  end

  test "a count agrees with its noun" do
    assert_equal "one night", W.count(1, "night")
    assert_equal "four nights", W.count(4, "night")
    assert_equal "13 nights", W.count(13, "night")
    assert_equal "zero nights", W.count(0, "night")
    assert_equal "two lunches", W.count(2, "lunch")
  end

  test "points are counted the same way" do
    assert_equal "one point", W.points(1)
    assert_equal "three points", W.points(3)
    assert_equal "14 points", W.points(14)
  end

  test "insulin keeps one decimal and drops a trailing zero" do
    assert_equal "6 U", W.units(6.0)
    assert_equal "4.5 U", W.units(4.5)
    assert_equal "0.5 U", W.units(0.5)
    assert_equal "2.2 U", W.units(2.25)
    assert_equal "2.3 U", W.units(2.26)
    assert_equal "10 U", W.units(10)
  end

  test "grams are whole" do
    assert_equal "30 g", W.grams(30)
    assert_equal "48 g", W.grams(47.6)
  end

  test "a clock time reads the way a person says it" do
    assert_equal "12:00 am", W.clock(0)
    assert_equal "3:12 am", W.clock(3 * 60 + 12)
    assert_equal "11:05 am", W.clock(11 * 60 + 5)
    assert_equal "12:05 pm", W.clock(725)
    assert_equal "1:00 pm", W.clock(13 * 60)
    assert_equal "11:40 pm", W.clock(23 * 60 + 40)
  end

  test "a whole hour drops the minutes, and midnight closing a window is am" do
    assert_equal "2 am", W.hour(2)
    assert_equal "12 am", W.hour(0)
    assert_equal "12 pm", W.hour(12)
    assert_equal "5 pm", W.hour(17)
    assert_equal "12 am", W.hour(24), "a part of the day that runs to 24 ends at midnight"
  end

  test "a gap is minutes under an hour and hours and minutes above" do
    assert_equal "25 min later", W.gap(25)
    assert_equal "59 min later", W.gap(59)
    assert_equal "1 h later", W.gap(60)
    assert_equal "1 h 40 min later", W.gap(100)
    assert_equal "2 h later", W.gap(120)
    assert_equal "2 h 5 min later", W.gap(125)
  end

  test "a duration rounds to ten minutes under three quarters of an hour, says an hour and an hour and a half, and rounds to the half hour above" do
    assert_equal "about 40 minutes", W.duration(40)
    assert_equal "about 40 minutes", W.duration(42)
    assert_equal "about 20 minutes", W.duration(24)
    assert_equal "about two hours", W.duration(115)
    assert_equal "about two hours", W.duration(120)
    assert_equal "about two and a half hours", W.duration(150)
    assert_equal "about three hours", W.duration(175)
    assert_equal "about 13 hours", W.duration(13 * 60)
  end

  test "an hour and an hour and a half are said the way a person says them" do
    {
      44 => "about 40 minutes", 45 => "about an hour", 60 => "about an hour", 74 => "about an hour",
      75 => "about an hour and a half", 90 => "about an hour and a half",
      104 => "about an hour and a half", 105 => "about two hours", 119 => "about two hours",
      135 => "about two and a half hours"
    }.each { |minutes, words| assert_equal words, W.duration(minutes), "#{minutes} minutes" }
    assert_equal "about an hour", W.duration(-60), "a stretch has no sign"
    assert_equal "about an hour", W.duration(59.6), "it rounds the minutes first"
  end

  test "when the bolus went in, relative to the logged carbs" do
    assert_equal "15 minutes before the carbs you logged", W.dosing(15)
    assert_equal "5 minutes before the carbs you logged", W.dosing(5)
    assert_equal "together with the carbs you logged", W.dosing(4)
    assert_equal "together with the carbs you logged", W.dosing(0)
    assert_equal "together with the carbs you logged", W.dosing(-4)
    assert_equal "5 minutes after the carbs you logged", W.dosing(-5)
    assert_equal "20 minutes after the carbs you logged", W.dosing(-20)
    assert_equal "with no bolus logged", W.dosing(nil)
  end

  test "the period a title ends with" do
    today = Date.new(2026, 8, 31)

    assert_equal "this fortnight", W.period_phrase(Window.new(end_date: today, days: 14, today: today))
    assert_equal "this month", W.period_phrase(Window.new(end_date: today, days: 30, today: today))
    assert_equal "these three months", W.period_phrase(Window.new(end_date: today, days: 90, today: today))
    assert_equal "in this period", W.period_phrase(Window.new(end_date: today, days: 21, today: today))
    assert_equal "in this period", W.period_phrase(Window.new(end_date: today, days: 7, today: today))
  end

  test "the four parts of the day have a word list each, in the same order" do
    [ W::WHEN, W::SPAN, W::PLURAL, W::SINGLE, W::EXPWIN ].each do |list|
      assert_equal 4, list.length
    end

    assert_equal "the night", W::WHEN[0]
    assert_equal "midnight and six", W::SPAN[0]
    assert_equal "eleven and five", W::SPAN[2]
    assert_equal "afternoons", W::PLURAL[2]
    assert_equal "evening", W::SINGLE[3]
    assert_equal "nights", W::EXPWIN[0]
  end

  test "meal slots are named and pluralised" do
    assert_equal "breakfast", W.slot(:breakfast)
    assert_equal "breakfasts", W.slot(:breakfast, plural: true)
    assert_equal "lunches", W.slot(:lunch, plural: true)
    assert_equal "dinners", W.slot(:dinner, plural: true)
    assert_equal "lunch", W.slot("lunch")
  end

  test "no helper says anything the copy laws forbid" do
    phrases = [ W::WHEN, W::SPAN, W::PLURAL, W::SINGLE, W::EXPWIN, W::SLOTS.values,
                [ W::NO_BOLUS, W::WITH_MEAL ], W::NUMBERS,
                (0..24).map { W.hour(it) }, [ 40, 60, 90, 115, 150, 780 ].map { W.duration(it) },
                [ 15, 0, -20, nil ].map { W.dosing(it) },
                [ 14, 30, 90, 21 ].map { |d|
                  W.period_phrase(Window.new(end_date: Date.new(2026, 8, 31), days: d,
                                             today: Date.new(2026, 8, 31)))
                } ].flatten

    forbidden = /\b(worse|bad|poor|failure|over-?correct|over-?treat|fighting|took over|missed|
                  forgot|should|compliance|control)\b/xi

    phrases.each do |phrase|
      assert_no_match forbidden, phrase
      assert_not_includes phrase, "—", "the UI has one dash and it is not here"
    end
  end
end
