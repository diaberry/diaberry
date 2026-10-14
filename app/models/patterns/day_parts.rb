module Patterns
  # Your day in four parts (SPEC §8.4.3). The hours under each name are
  # written when the tile is, because they are in the reader's own clock
  # (SPEC §4.9) and a constant cannot know whose.
  #
  # The hours are the ones the patterns, the experiments and the words use
  # (`Insights::Context::DAY_WINDOWS`), so a pattern that says *mornings, 6 am
  # to 11 am* and the Morning tile beside it cover the same hours. A test holds
  # the two together.
  class DayParts
    PARTS = [
      { label: "Night", from: 0, to: 6 },
      { label: "Morning", from: 6, to: 11 },
      { label: "Afternoon", from: 11, to: 17 },
      { label: "Evening", from: 17, to: 24 }
    ].freeze

    Part = Struct.new(:label, :hours, :tir, :note, :tone, keyword_init: true) do
      def any? = tir.present?
      def off_target? = tone != :target
    end

    def initialize(readings, low:, high:)
      @readings = readings
      @low = low
      @high = high
    end

    def parts
      @parts ||= PARTS.map { part_for(it) }
    end

    private

    def part_for(definition)
      hours = "#{Clock.hour(definition[:from])} – #{Clock.hour(definition[:to])}"
      inside = @readings.select do |reading|
        reading[:minute] >= definition[:from] * 60 && reading[:minute] < definition[:to] * 60
      end

      if inside.empty?
        return Part.new(label: definition[:label], hours: hours, tir: nil,
                        note: "no readings", tone: :none)
      end

      stats = Glucose::Stats.new(inside.map { it[:value] }, low: @low, high: @high)
      tone = tone_for(stats)

      Part.new(label: definition[:label], hours: hours, tir: stats.tir.round,
               note: note_for(tone), tone: tone)
    end

    def tone_for(stats)
      return :target if stats.tir >= Glucose::Aggregate::GOOD_TIR
      stats.pct_low >= stats.pct_high ? :low : :high
    end

    def note_for(tone)
      case tone
      when :target then "mostly in range"
      when :low then "runs low"
      when :high then "runs high"
      end
    end
  end
end
