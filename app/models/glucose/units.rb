module Glucose
  # The only place a glucose number becomes a string.
  #
  # Everything in the database is mg/dL (Nightscout's native unit). The user
  # picks a display unit once and every screen converts at the edge.
  module Units
    MGDL_PER_MMOL = 18.0182

    MMOL = "mmol".freeze
    MGDL = "mgdl".freeze
    ALL  = [ MMOL, MGDL ].freeze

    LABELS = { MMOL => "mmol/L", MGDL => "mg/dL" }.freeze

    # Target-range bounds, from SPEC §8.1, expressed in mmol/L.
    LOW_BOUNDS  = (3.0..5.6).freeze
    HIGH_BOUNDS = (7.0..13.9).freeze
    MIN_GAP_MMOL = 1.0

    class << self
      def mgdl?(units) = units.to_s == MGDL
      def label(units) = LABELS.fetch(units.to_s, LABELS[MMOL])

      # mg/dL -> the number the user reads
      def display(mgdl, units:)
        return nil if mgdl.nil?
        mgdl?(units) ? mgdl.round : (mgdl / MGDL_PER_MMOL).round(1)
      end

      # mg/dL -> the string the user reads ("7.8" / "140")
      def format(mgdl, units:, with_unit: false)
        return "—" if mgdl.nil?
        text = mgdl?(units) ? mgdl.round.to_s : ("%.1f" % (mgdl / MGDL_PER_MMOL))
        with_unit ? "#{text} #{label(units)}" : text
      end

      # A display number the user typed -> canonical mg/dL, rounded to a reading.
      def to_mgdl(value, units:)
        return nil if value.nil? || value.to_s.strip.empty?
        mgdl?(units) ? value.to_f.round : (value.to_f * MGDL_PER_MMOL).round
      end

      # Same, but for target-range boundaries: kept as a float so stepping by
      # 0.1 mmol round-trips exactly.
      def range_to_mgdl(value, units:)
        return nil if value.nil? || value.to_s.strip.empty?
        mgdl?(units) ? value.to_f : value.to_f * MGDL_PER_MMOL
      end

      # The smallest step a stepper control moves, in mg/dL.
      def step_mgdl(units) = mgdl?(units) ? 1.0 : 0.1 * MGDL_PER_MMOL

      def min_gap_mgdl = MIN_GAP_MMOL * MGDL_PER_MMOL

      def low_bounds_mgdl  = mmol_range_to_mgdl(LOW_BOUNDS)
      def high_bounds_mgdl = mmol_range_to_mgdl(HIGH_BOUNDS)

      # "3.9 to 10.0 mmol/L" — the short range label used in the rail footer.
      def range_label(low_mgdl, high_mgdl, units:)
        "#{format(low_mgdl, units:)}–#{format(high_mgdl, units:)}"
      end

      # Snap a mg/dL value onto the display grid (whole mg/dL, or 0.1 mmol).
      def snap(mgdl, units:)
        return nil if mgdl.nil?
        mgdl?(units) ? mgdl.round.to_f : ((mgdl / MGDL_PER_MMOL).round(1) * MGDL_PER_MMOL)
      end

      private

      def mmol_range_to_mgdl(range)
        (range.begin * MGDL_PER_MMOL)..(range.end * MGDL_PER_MMOL)
      end
    end
  end
end
