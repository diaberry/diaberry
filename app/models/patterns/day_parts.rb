module Patterns
  # Your day in four parts (SPEC §8.4.3).
  class DayParts
    PARTS = [
      { label: "Night", from: 0, to: 6, hours: "12 am – 6 am" },
      { label: "Morning", from: 6, to: 12, hours: "6 am – 12 pm" },
      { label: "Afternoon", from: 12, to: 18, hours: "12 pm – 6 pm" },
      { label: "Evening", from: 18, to: 24, hours: "6 pm – 12 am" }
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
      inside = @readings.select do |reading|
        reading[:minute] >= definition[:from] * 60 && reading[:minute] < definition[:to] * 60
      end

      if inside.empty?
        return Part.new(label: definition[:label], hours: definition[:hours], tir: nil,
                        note: "no readings", tone: :none)
      end

      stats = Glucose::Stats.new(inside.map { it[:value] }, low: @low, high: @high)
      tone = tone_for(stats)

      Part.new(label: definition[:label], hours: definition[:hours], tir: stats.tir.round,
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
