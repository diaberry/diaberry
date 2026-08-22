module Patterns
  # What your tags explain (SPEC §8.4.5): for each tag used in the window, how
  # the days it marks compare with the days it does not.
  #
  # Computed over the unfiltered window on purpose — hiding a tag's days and
  # then asking what that tag explains would answer itself.
  class TagExplanations
    Row = Struct.new(:tag, :days, :tagged_tir, :other_tir, :difference, :hidden, keyword_init: true) do
      def hidden? = hidden
      def better? = difference.positive?
      def comparable? = other_tir.present?
    end

    def initialize(window, stats:, hidden_tags: [])
      @window = window
      @stats = Array(stats)
      @hidden = Array(hidden_tags)
    end

    def rows
      @rows ||= tags_in_window.filter_map { row_for(it) }
    end

    def any? = rows.any?

    private

    def stats_by_day = @stats_by_day ||= @stats.index_by(&:day)

    def days_by_tag
      @days_by_tag ||= DayTag.joins(:tag).where(day: @window.dates)
                             .order("tags.position")
                             .pluck("tags.name", :day)
                             .each_with_object({}) { |(name, day), out| (out[name] ||= []) << day }
    end

    def tags_in_window = days_by_tag.keys

    def row_for(name)
      tagged_days = days_by_tag[name].filter_map { stats_by_day[it] }.select(&:any_readings?)
      return nil if tagged_days.empty?

      other_days = (@stats - tagged_days).select(&:any_readings?)
      tagged_tir = Glucose::Aggregate.new(tagged_days, days: tagged_days.length).tir
      other_tir = other_days.any? ? Glucose::Aggregate.new(other_days, days: other_days.length).tir : nil

      Row.new(tag: name, days: days_by_tag[name].length, tagged_tir: tagged_tir.round,
              other_tir: other_tir&.round,
              difference: other_tir ? (tagged_tir - other_tir).round : 0,
              hidden: @hidden.include?(name))
    end
  end
end
