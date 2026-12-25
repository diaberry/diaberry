module Insights
  # The values every Patterns sentence interpolates (SPEC §9, the language
  # law). Words zero to twelve go into anything a person reads as a sentence;
  # digits stay digits in a readout — a percentage, a glucose value, a clock
  # time, grams, units, `Day 6 of 14`. The sentences themselves are templates
  # in `config/locales/en.yml` under `patterns.*`; this module fills them.
  module Words
    NUMBERS = %w[zero one two three four five six seven eight nine ten eleven twelve].freeze

    # The four parts of the day, indexed as `Context::DAY_WINDOWS` is.
    WHEN   = [ "the night", "the mornings", "the afternoons", "the evenings" ].freeze
    SPAN   = [ "midnight and six", "six and eleven in the morning",
               "eleven and five", "five and midnight" ].freeze
    PLURAL = %w[nights mornings afternoons evenings].freeze
    SINGLE = %w[night morning afternoon evening].freeze
    # The experiment window key each part pre-selects on the form.
    EXPWIN = %w[nights mornings afternoons evenings].freeze

    SLOTS = { breakfast: "breakfast", lunch: "lunch", dinner: "dinner" }.freeze

    NO_BOLUS   = "with no bolus logged".freeze
    WITH_MEAL  = "together with the carbs you logged".freeze

    class << self
      def number(n)
        i = n.to_i
        i.between?(0, 12) ? NUMBERS[i] : i.to_s
      end

      def cap(string) = string.to_s.sub(/\A./) { it.upcase }

      # "one night", "four nights", "13 nights".
      def count(n, noun) = "#{number(n)} #{noun.to_s.pluralize(n.to_i)}"

      def points(n) = count(n, "point")

      # Insulin reads as the rail and the timeline read it: one decimal, and a
      # trailing zero dropped because nobody says "six point zero units".
      def units(u) = "#{format('%.1f', u).sub(/\.0\z/, '')} U"

      def grams(g) = "#{g.round} g"

      # "3:12 am", "12:05 pm", "11:40 pm" — minute of the local day. A clock
      # time is a readout, so it stays digits; `Clock` writes it (SPEC §4.9).
      def clock(minute) = Clock.time(minute)

      # "2 am", "12 pm", "5 pm" — a whole hour. 24 is "12 am": a part of the
      # day that runs to 24 ends at the midnight the next one starts from.
      def hour(h) = Clock.hour(h)

      # How long after something else: "25 min later", "2 h later",
      # "1 h 40 min later".
      def gap(minutes)
        m = minutes.to_i
        return "#{m} min later" if m < 60
        hours, rest = m.divmod(60)
        rest.zero? ? "#{hours} h later" : "#{hours} h #{rest} min later"
      end

      # A stretch of time, said the way a person would: "about 40 minutes" to
      # the nearest ten under three quarters of an hour, then "about an hour"
      # and "about an hour and a half" (nobody says "about 60 minutes"), then
      # "about two hours" or "about two and a half hours" to the nearest half
      # hour. `PatternsHelper::TIME_PHRASE` binds every shape written here.
      def duration(minutes)
        m = minutes.abs.round
        return "about #{(m / 10.0).round * 10} minutes" if m < 45
        return "about an hour" if m < 75
        return "about an hour and a half" if m < 105

        whole, half = (m / 30.0).round.divmod(2)
        "about #{number(whole)}#{half.zero? ? '' : ' and a half'} hours"
      end

      # When the meal's bolus went in, relative to the food. Positive minutes
      # are a pre-bolus; nil is no bolus we can see.
      def dosing(minutes)
        return NO_BOLUS if minutes.nil?
        m = minutes.round
        return "#{m} minutes before the carbs you logged" if m >= 5
        return "#{m.abs} minutes after the carbs you logged" if m <= -5
        WITH_MEAL
      end

      # "this fortnight" / "this month" / "these three months" — the phrase a
      # rule title ends with. Anything unusual stays vague on purpose.
      def period_phrase(window)
        case window.length
        when 14 then "this fortnight"
        when 28..31 then "this month"
        when 88..92 then "these three months"
        else "in this period"
        end
      end

      def slot(key, plural: false)
        name = SLOTS.fetch(key.to_sym)
        plural ? name.pluralize : name
      end
    end
  end
end
