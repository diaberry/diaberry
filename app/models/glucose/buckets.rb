module Glucose
  # The five range buckets of the international consensus (PLAN §4.2).
  # Thresholds are mg/dL; 54 is 3.0 mmol/L and 250 is 13.9 mmol/L.
  module Buckets
    VERY_LOW_MGDL  = 54
    VERY_HIGH_MGDL = 250

    KEYS       = %i[vlow low target high vhigh].freeze
    LOW_KEYS   = %i[vlow low].freeze
    HIGH_KEYS  = %i[high vhigh].freeze

    # Fill colours for bars and dots.
    FILL = {
      vlow:   "color-mix(in oklab, var(--coral-500) 82%, #3B2A22)",
      low:    "color-mix(in oklab, var(--coral-500) 62%, var(--paper))",
      target: "var(--green-500)",
      high:   "var(--violet-300)",
      vhigh:  "var(--violet-500)"
    }.freeze

    # Text colours for the same buckets.
    TEXT = {
      vlow:   "color-mix(in oklab, var(--coral-500) 82%, #3B2A22)",
      low:    "var(--coral-500)",
      target: "var(--green-700)",
      high:   "var(--violet-400)",
      vhigh:  "var(--violet-600)"
    }.freeze

    # The coarse three-segment palette used by calendar cells.
    COARSE_LOW    = "var(--coral-500)".freeze
    COARSE_TARGET = "var(--green-500)".freeze
    COARSE_HIGH   = "var(--violet-400)".freeze

    class << self
      def classify(value_mgdl, low:, high:)
        return :vlow  if value_mgdl < VERY_LOW_MGDL
        return :low   if value_mgdl < low
        return :target if value_mgdl <= high
        return :high  if value_mgdl <= VERY_HIGH_MGDL
        :vhigh
      end

      def fill(key) = FILL.fetch(key.to_sym)
      def text(key) = TEXT.fetch(key.to_sym)

      # Human labels, used in the rail breakdown and report bands.
      def label(key)
        case key.to_sym
        when :vlow   then "Very low"
        when :low    then "Low"
        when :target then "In target"
        when :high   then "High"
        when :vhigh  then "Very high"
        end
      end

      # The range each bucket covers, in the user's display unit.
      def range_label(key, low:, high:, units:)
        f = ->(v) { Glucose::Units.format(v, units:) }
        case key.to_sym
        when :vlow   then "< #{f.call(VERY_LOW_MGDL)}"
        when :low    then "#{f.call(VERY_LOW_MGDL)}–#{f.call(low)}"
        when :target then "#{f.call(low)}–#{f.call(high)}"
        when :high   then "#{f.call(high)}–#{f.call(VERY_HIGH_MGDL)}"
        when :vhigh  then "> #{f.call(VERY_HIGH_MGDL)}"
        end
      end
    end
  end
end
