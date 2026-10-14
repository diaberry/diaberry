module Glucose
  # A window's numbers, built from `day_stats` rows only — never from raw
  # readings (SPEC §11.2). The pooled standard deviation is exact: each day
  # stores the population SD of its own readings, so the variance of the whole
  # window can be recovered from the per-day means and SDs.
  class Aggregate
    GOOD_TIR = 70.0
    GOOD_CV = 36.0
    GOOD_AVG_MGDL = 154.0
    # The consensus quotes this goal as 154 mg/dL and 8.6 mmol/L. Converting
    # 154 gives 8.5, so the label is the number each unit's guidance actually
    # uses while the comparison stays on the canonical mg/dL value.
    GOOD_AVG_LABELS = { Units::MMOL => "8.6", Units::MGDL => "154" }.freeze
    GOOD_GMI = 7.0
    SENSOR_PARTIAL_BELOW = 85.0

    attr_reader :days, :readings_count, :expected_count

    # The window's own days are what sensor wear is measured over, so a window
    # built this way answers it truthfully; one built by hand with no dates to
    # give falls back to the average over the rows it has.
    def self.for_window(window, stats: nil)
      rows = stats || DayStat.between(window.start_date, window.end_date).to_a
      new(rows, days: window.length, wear: Wear.new(rows, dates: window.to_a, today: window.today))
    end

    def initialize(stats, days: nil, wear: nil)
      @stats = Array(stats)
      @days = days || @stats.length
      @wear = wear
      @readings_count = @stats.sum(&:readings_count)
      @expected_count = @stats.sum(&:expected_count)
    end

    def any? = @readings_count.positive?

    def pct(key)
      return 0.0 unless any?
      weighted { it.public_send(:"pct_#{key}") }
    end

    Buckets::KEYS.each { |key| define_method(:"pct_#{key}") { pct(key) } }

    def pct_low_total  = Buckets::LOW_KEYS.sum { pct(it) }
    def pct_high_total = Buckets::HIGH_KEYS.sum { pct(it) }
    def tir = pct(:target)

    def average_mgdl
      return nil unless any?
      weighted { it.avg_mgdl.to_f }
    end

    # Pooled population variance across every reading in the window.
    def sd_mgdl
      return nil unless any?
      mean = average_mgdl
      second_moment = weighted { it.sd_mgdl.to_f**2 + it.avg_mgdl.to_f**2 }
      Math.sqrt([ second_moment - mean**2, 0.0 ].max)
    end

    def cv
      mean = average_mgdl
      return nil if mean.nil? || mean.zero?
      sd_mgdl / mean * 100
    end

    def gmi
      mean = average_mgdl
      return nil if mean.nil?
      Stats::GMI_INTERCEPT + Stats::GMI_SLOPE * mean
    end

    def bolus_per_day = per_day { it.bolus_units }
    def basal_per_day = per_day { it.basal_units }
    def carbs_per_day = per_day { it.carbs_g }
    def insulin_per_day = bolus_per_day + basal_per_day

    # Over every day that counts (`Glucose::Wear`, SPEC §4.6), a day with no
    # row counting as none. An aggregate that was not given its days can only
    # average the rows it holds, which is the answer to a different question.
    def sensor_pct
      return @wear.pct if @wear
      return 0.0 if @stats.empty?
      @stats.sum(&:sensor_pct) / @stats.length
    end

    # NULL across the whole window means the tile is hidden: an MDI user never
    # sees a bogus 0% (SPEC §4.7).
    def automated?
      @stats.any? { it.auto_pct.present? }
    end

    def auto_pct
      known = @stats.filter_map(&:auto_pct)
      return nil if known.empty?
      known.sum / known.length
    end

    def days_with_data = @stats.count(&:any_readings?)

    def tir_met? = tir >= GOOD_TIR
    def cv_met?  = cv.present? && cv <= GOOD_CV
    def sensor_partial? = sensor_pct < SENSOR_PARTIAL_BELOW

    # Which side of the range dominates, for the off-target colour.
    def dominant_side = pct_low_total >= pct_high_total ? :low : :high

    private

    def weighted
      total = @readings_count
      return 0.0 if total.zero?
      @stats.sum { |stat| yield(stat) * stat.readings_count } / total
    end

    def per_day
      return 0.0 if @days.zero?
      @stats.sum { |stat| yield(stat) } / @days
    end
  end
end
