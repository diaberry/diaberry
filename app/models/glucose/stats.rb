module Glucose
  # Aggregation math over a list of mg/dL values (SPEC §4.3).
  class Stats
    GMI_INTERCEPT = 3.31
    GMI_SLOPE     = 0.02392

    attr_reader :counts, :count, :average_mgdl, :sd_mgdl, :min_mgdl, :max_mgdl

    def self.quantile(sorted, p)
      return 0.0 if sorted.empty?
      i  = (sorted.length - 1) * p
      lo = i.floor
      hi = i.ceil
      sorted[lo] + (sorted[hi] - sorted[lo]) * (i - lo)
    end

    def initialize(values, low:, high:)
      @low = low
      @high = high
      @count = values.length
      @counts = Buckets::KEYS.index_with(0)
      sum = 0.0
      values.each do |v|
        @counts[Buckets.classify(v, low: low, high: high)] += 1
        sum += v
      end
      @average_mgdl = @count.zero? ? nil : sum / @count
      @sd_mgdl =
        if @count.zero?
          nil
        else
          mean = @average_mgdl
          Math.sqrt(values.sum { |v| (v - mean)**2 } / @count)
        end
      @min_mgdl = values.min
      @max_mgdl = values.max
    end

    def pct(key)
      return 0.0 if @count.zero?
      @counts.fetch(key.to_sym) * 100.0 / @count
    end

    def pct_low  = Buckets::LOW_KEYS.sum { pct(it) }
    def pct_high = Buckets::HIGH_KEYS.sum { pct(it) }

    def tir = pct(:target)

    def cv
      return nil if @average_mgdl.nil? || @average_mgdl.zero?
      @sd_mgdl / @average_mgdl * 100
    end

    def gmi
      return nil if @average_mgdl.nil?
      GMI_INTERCEPT + GMI_SLOPE * @average_mgdl
    end

    def any? = @count.positive?
  end
end
