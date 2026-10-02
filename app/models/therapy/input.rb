module Therapy
  # What an editor sent, read back into the shape the column stores
  # (SPEC §3.19, §8.11.3).
  #
  # The mirror of `Therapy::Value`: that turns a stored value into words, this
  # turns the words back. Two rules run through all of it:
  #
  # - **Glucose comes back canonical.** A field showing mmol/L submits mmol/L,
  #   and mg/dL is what is stored (§4.1).
  # - **Bounds are the row's own.** A number outside them, or one that is not a
  #   number, is unreadable rather than clamped — the editor clamps as you
  #   type, so a request that arrives out of range was not made by the page.
  module Input
    # Distinguishable from nil, which is a legitimate answer for a row nobody
    # filled in.
    UNREADABLE = :__unreadable__

    # What an enum's `Other…` chip submits, so the typed field is what counts.
    OTHER = "__other__".freeze

    class << self
      def read(row, value, extra: {}, units: nil)
        units ||= Current.user&.units

        case row.type
        when "bool"    then truthy?(value)
        when "text"    then text(value)
        when "enum"    then option(row, value, extra[:other])
        when "num"     then number(row, value, units)
        when "range"   then range(row, value, extra[:high], units)
        when "boolnum" then boolnum(row, value, extra[:on], extra[:high], units)
        when "hour"    then hour(value)
        when "sched"   then schedule(row, extra[:steps], units)
        else UNREADABLE
        end
      end

      private

      def truthy?(value) = [ true, "true", "1", 1, "on" ].include?(value)

      def text(value)
        trimmed = value.to_s.strip
        trimmed.presence || UNREADABLE
      end

      # An option the user typed under `Other…` counts, because a device list
      # trimmed to what a person might own will always be missing somebody's.
      def option(row, value, other)
        return (row.closed? ? UNREADABLE : text(other)) if value.to_s == OTHER

        chosen = value.to_s.strip
        return UNREADABLE if chosen.empty?
        row.options.nil? || row.options.include?(chosen) ? chosen : UNREADABLE
      end

      def number(row, value, units)
        canonical(row, value, units)
      end

      # A whole hour of the day, 0 to 23, as Trio's From and To are.
      def hour(value)
        text = value.to_s.strip
        text.match?(/\A([01]?\d|2[0-3])\z/) ? text.to_i : UNREADABLE
      end

      def range(row, low, high, units)
        pair = [ canonical(row, low, units), canonical(row, high, units) ]
        return UNREADABLE if pair.include?(UNREADABLE)
        # A range whose ends are the wrong way round is not a range.
        pair.first <= pair.last ? pair : UNREADABLE
      end

      # Off keeps whatever number was last set: a toggle turned off has not
      # forgotten the minutes it was holding.
      def boolnum(row, value, on, high, units)
        return { "on" => false, "val" => last_amount(row, value, high, units) } unless truthy?(on)

        held = amount(row, value, high, units)
        return UNREADABLE if held == UNREADABLE
        { "on" => true, "val" => held }
      end

      # What sits under a switch: one number, or a low–high pair where the row
      # is a range — a Loop preset's Target Range.
      def amount(row, value, high, units)
        row.range? ? range(row, value, high, units) : canonical(row, value, units)
      end

      def last_amount(row, value, high, units)
        found = amount(row, value, high, units)
        found == UNREADABLE ? nil : found
      end

      # Segments in the order they arrived, sorted by start time so the day
      # reads forwards however the editor was left. A duplicate boundary is
      # unreadable: two segments cannot start at the same minute.
      def schedule(row, steps, units)
        list = Array(steps).filter_map { step(row, it, units) }
        return UNREADABLE if list.empty? || list.include?(UNREADABLE)

        times = list.map { it["t"] }
        return UNREADABLE if times.uniq.length != times.length
        list.sort_by { it["t"] }
      end

      def step(row, sent, units)
        return nil if sent.blank?

        time = clock(sent[:t] || sent["t"])
        return UNREADABLE if time.nil?

        value = if row.range?
          low = canonical(row, sent[:v] || sent["v"], units)
          high = canonical(row, sent[:high] || sent["high"], units)
          return UNREADABLE if [ low, high ].include?(UNREADABLE) || low > high
          [ low, high ]
        else
          canonical(row, sent[:v] || sent["v"], units)
        end
        return UNREADABLE if value == UNREADABLE

        { "t" => time, "v" => value }
      end

      def clock(value)
        text = value.to_s.strip
        return nil unless text.match?(/\A([01]\d|2[0-3]):[0-5]\d\z/)
        text
      end

      # A number in the unit on screen, out as the unit the column holds, and
      # refused rather than clamped when it is outside the row's own bounds.
      #
      # A glucose value is stored as a **whole mg/dL**, the way the phone holds
      # it and the way the trees write their defaults — not as the float a
      # 0.1 mmol step converts to. It still round-trips: 7.8 mmol/L stores 141
      # and reads back 7.8.
      def canonical(row, value, units)
        text = value.to_s.strip
        return UNREADABLE if text.empty?
        return UNREADABLE unless text.match?(/\A-?\d+(\.\d+)?\z/)

        shown = text.to_f
        return UNREADABLE if out_of_bounds?(row, shown, units)

        row.glucose? ? Glucose::Units.to_mgdl(shown, units: units) : rounded(row, shown, units)
      end

      def out_of_bounds?(row, shown, units)
        low = row.min_for(units)
        high = row.max_for(units)
        (low && shown < low - 1e-9) || (high && shown > high + 1e-9)
      end

      def rounded(row, shown, units)
        places = row.dec_for(units)
        typed = places.zero? ? shown.round : shown.round(places)
        row.stored(typed)
      end
    end
  end
end
