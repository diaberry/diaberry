module Insights
  # What sits behind a pattern: the actual days the claim was computed from
  # (SPEC §8.4.2). A pattern row used to be a dead statement — true, and
  # impossible to check. Opening one now shows the days themselves, each with a
  # sparkline of that day's trace and a dot on the moment that matters.
  #
  # `lead` is the small-caps line above the rows. `counterweight` is the grey
  # line under them: a claim without its denominator is a horoscope, so every
  # rule that names days also says how many days it did not name.
  Evidence = Struct.new(:lead, :rows, :counterweight, keyword_init: true) do
    def any? = rows.present?

    def shown = rows.first(Thresholds::SOURCES_SHOWN)
    def rest = [ rows.length - Thresholds::SOURCES_SHOWN, 0 ].max
    def more? = rest.positive?
  end
end
