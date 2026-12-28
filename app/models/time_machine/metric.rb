module TimeMachine
  # The four tabs (SPEC §8.4.8). `least` is the narrowest a colour scale may be,
  # so two near-equal months do not look far apart.
  Metric = Data.define(:key, :least) do
    def self.all = [ new("tir", 20), new("low", 5), new("insulin", 15), new("carbs", 40) ]

    # The tabs this person has: Insulin once a day can be told, Carbs when they
    # count carbs.
    def self.available(history, carbs:)
      all.reject { (it.key == "insulin" && !history.insulin?) || (it.key == "carbs" && !carbs) }
    end

    # The tab asked for, or In range for one that is unknown or not there.
    def self.pick(asked, from:) = from.find { it.key == asked } || from.first

    # The number for a tally, or nil for "No data". A month nobody logged a carb
    # in has no carbs figure: that is not the same as eating none.
    def value(tally)
      case key
      when "tir" then (tally.in_range.fdiv(tally.readings) if tally.readings.positive?)
      when "low" then (tally.low.fdiv(tally.readings) if tally.readings.positive?)
      when "insulin" then (tally.insulin.fdiv(tally.insulin_days) if tally.insulin_days.positive?)
      when "carbs" then (tally.carbs.fdiv(tally.carb_days) if tally.carbs.positive?)
      end
    end

    # How many days stand behind that number.
    def days(tally)
      case key
      when "tir", "low" then tally.reading_days
      when "insulin" then tally.insulin_days
      when "carbs" then tally.carbs.positive? ? tally.carb_days : 0
      end
    end

    # Fewer than a week behind a month: shown, with no say in the colours.
    def thin?(tally) = days(tally).between?(1, History::THIN_BELOW - 1)

    # Lows keep a decimal, where a point is a large part of the number.
    def format(value)
      number = key == "low" ? Kernel.format("%.1f", value) : value.round
      text("value", n: number)
    end

    def label = text("label")
    def more = text("more")
    def spoken = text("spoken")

    private

    def text(name, **values) = I18n.t("patterns.time_machine.metrics.#{key}.#{name}", **values)
  end
end
