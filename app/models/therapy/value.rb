module Therapy
  # The one place a therapy setting becomes a string (SPEC §8.11.7).
  #
  # Used by the sheet's rows, by the change sheet's struck-through old value,
  # by the timeline's deltas and by the per-segment lines beneath them — one
  # function, so a row and its own history can never disagree about how a
  # number reads.
  #
  # **The unit belongs to the setting, so it is never typed and never stored.**
  # It is appended here, which is also what lets `@g` resolve to whichever unit
  # the reader uses (§4.1) and lets a stored mg/dL value print as mmol/L
  # without anything being converted in the database.
  module Value
    # Nothing written down yet. The sheet draws it in `--ink-200`.
    EMPTY = "—".freeze

    # A span and a count, never the list: six values in a row were unreadable
    # at a glance.
    SEGMENT_JOIN = "  |  ".freeze

    # An en dash, as every range in Diaberry uses.
    RANGE_DASH = "–".freeze

    class << self
      # The row on the sheet: a schedule of several segments is only its count,
      # because the span beside it wrapped the value onto a second line on a
      # phone. The change sheet and the timeline keep the full `format`.
      def brief(row, value, units: nil)
        list = row.type == "sched" ? steps(value) : []
        return format(row, value, units: units) if list.length < 2

        "#{list.length} segments"
      end

      # The whole value as the user reads it.
      def format(row, value, units: nil)
        units ||= default_units
        return EMPTY if nothing?(row, value)

        case row.type
        when "bool"          then value ? "On" : "Off"
        when "enum", "text"  then value.to_s
        when "num"           then said?(value) ? value.to_s : with_unit(number(row, value, units), row, units)
        when "hour"          then Clock.hour(value.to_i)
        when "boolnum"       then boolnum(row, value, units)
        when "range"         then with_unit(pair(row, value, units), row, units)
        when "sched"         then schedule(row, value, units)
        else EMPTY
        end
      end

      # The same value with its unit left off, for the left-hand side of a
      # delta: `30 → 90 min` says the unit once, because both halves share it.
      def bare(row, value, units: nil)
        units ||= default_units
        return EMPTY if nothing?(row, value)

        case row.type
        when "num"   then said?(value) ? value.to_s : number(row, value, units)
        when "range" then pair(row, value, units)
        else format(row, value, units: units)
        end
      end

      # The number as a field holds it: a length of time is minutes there,
      # because a number box cannot hold `1 h 30 m`, and everything else is
      # what `bare` says.
      def field(row, value, units: nil)
        return value.round.to_s if row.hm? && value.is_a?(Numeric)
        bare(row, value, units: units)
      end

      # The same length as a duration's two boxes hold it: whole hours, and the
      # minutes left over. A box that would hold zero is left empty, because
      # an empty box means zero there and `1 hr` is how one hour is written.
      def duration_parts(value)
        return [ "", "" ] unless value.is_a?(Numeric)

        hours, minutes = value.round.divmod(60)
        [ hours.zero? ? "" : hours.to_s, minutes.zero? ? "" : minutes.to_s ]
      end

      # What the field will take, for the one moment the change sheet's Save is
      # grey with nothing on screen saying why (SPEC §8.11.3).
      #
      # Said as a range rather than as a refusal: it is the same sentence
      # before you get it wrong as after, and it answers all three ways a
      # number field can be invalid — empty, out of bounds, and off the step —
      # with one line, so nothing has to branch on which.
      #
      # The step is named only when it is coarser than the decimals already
      # imply: `0.1 mmol/L` in steps of 0.1 says nothing twice.
      def bounds(row, units: nil)
        units ||= default_units
        low, high = row.min_for(units), row.max_for(units)
        return nil if low.nil? && high.nil?

        "#{span_of(row, low, high, units)}#{steps_of(row, units)}."
      end

      # One step of a schedule: a number, or a low–high pair on a range-valued
      # one. `with_unit: false` for the left of a delta, as above.
      def segment(row, value, units: nil, with_unit: true)
        units ||= default_units
        text = row.range? ? pair(row, value, units) : number(row, value, units)
        with_unit ? with_unit(text, row, units) : text
      end

      # What a stored value amounts to for the purpose of "did this change" —
      # the string the user would read. Two mg/dL values a hair apart are one
      # number in mmol/L, and a change nobody can see is not a change.
      def same?(row, one, other, units: nil)
        units ||= default_units
        format(row, one, units: units) == format(row, other, units: units)
      end

      # Whether the row has anything written down at all. False and zero are
      # values; nil, "" and an empty schedule are not.
      def nothing?(row, value)
        return true if value.nil?
        return true if value.is_a?(String) && value.strip.empty?
        return true if row.type == "sched" && steps(value).empty?
        return true if row.type == "range" && Array(value).compact.empty?
        false
      end

      def steps(value) = value.is_a?(Array) ? value : []

      private

      def default_units = Current.user&.units || Glucose::Units::MMOL

      # A bound is one number in the row's own unit whatever the row's type is —
      # a schedule's bounds are the bounds of each of its segments — so these
      # do not go through `format`, which would read a scalar on a `sched` row
      # as nothing at all, nor through `number`, which would convert a glucose
      # bound a second time: `min_for` has already resolved it for the unit on
      # screen. The unit is said once, on whichever end of the span carries it.
      def span_of(row, low, high, units)
        return "Between #{figure(row, low, units)} and #{amount(row, high, units)}" if low && high
        return "#{amount(row, high, units)} at most" if high

        "#{amount(row, low, units)} at least"
      end

      # Nothing when a step is simply the finest number the decimals can say.
      # Printed to its own precision rather than the row's: Trio's carb ratio
      # is written in whole grams and moves half a gram at a time, and a step
      # rounded to the row's places would read "in steps of 0".
      def steps_of(row, units)
        step = row.step_for(units)
        places = row.dec_for(units)
        return "" if step.nil?
        return ", in steps of #{step.to_i} min" if row.hm?
        return "" if (step.to_f - 10.0**-places).abs < 1e-9

        ", in steps of #{("%.4f" % step).sub(/0+\z/, "").sub(/\.\z/, "")}"
      end

      def figure(row, value, units)
        return hours_minutes(value) if row.hm?
        fixed(row, value.to_f, units)
      end

      # The number to the row's places — or, on a `trim` row, to as many of
      # them as it needs: Loop prints `1 U/hr` and `0.85 U/hr` where Trio's
      # basal reads `1.00` and `0.85`.
      def fixed(row, number, units)
        text = "%.#{row.dec_for(units)}f" % number
        return text unless row.trim? && text.include?(".")

        text.sub(/0+\z/, "").sub(/\.\z/, "")
      end
      def amount(row, value, units) = with_unit(figure(row, value, units), row, units)

      # No space before a per-cent sign, one space before every other unit,
      # and nothing at all for a ratio — Trio's Autosens Max reads `1.2`.
      def with_unit(text, row, units)
        label = row.unit_label(units)
        # A duration already says `h` and `m`.
        return text if text.blank? || label.blank? || row.hm?
        label == "%" ? "#{text}%" : "#{text} #{label}"
      end

      # Glucose goes through `Glucose::Units`, which is the only thing allowed
      # to turn mg/dL into a number the reader sees.
      #
      # `%` rather than `format`, which is this module's own method name and
      # would call itself.
      def number(row, value, units)
        return "" if value.nil?
        return Glucose::Units.format(value.to_f, units: units) if row.glucose?
        return hours_minutes(value) if row.hm?
        fixed(row, row.shown(value).to_f, units)
      end

      # `1 h 30 m`, `45 m`, `2 h` — how Trio writes a length of time.
      def hours_minutes(minutes)
        hours, rest = minutes.to_f.round.divmod(60)
        return "#{rest} m" if hours.zero?
        return "#{hours} h" if rest.zero?
        "#{hours} h #{rest} m"
      end

      # What an earlier version of a row stored as words — a Duration of
      # "Indefinite" — is text, and reads as it was written rather than as
      # zero of something. Only history can hold one: the standing value of a
      # row is converted when the row's type changes.
      def said?(value) = value.is_a?(String)

      def pair(row, value, units)
        low, high = Array(value)
        return number(row, low, units) if high.nil?

        low_text = number(row, low, units)
        high_text = number(row, high, units)
        return low_text if low_text == high_text

        "#{low_text}#{RANGE_DASH}#{high_text}"
      end

      # `On · 55 min` / `Off`. A toggle with a number under it, so the number
      # is only worth showing when the toggle is on.
      def boolnum(row, value, units)
        on = value.is_a?(Hash) ? value["on"] : value
        return "Off" unless on

        amount = value.is_a?(Hash) ? value["val"] : nil
        return "On" if amount.nil?

        shown = row.range? ? pair(row, amount, units) : number(row, amount, units)
        "On · #{with_unit(shown, row, units)}"
      end

      # The collapsed row: the span the day covers and how many segments it
      # took, or the value plainly when there is only one.
      def schedule(row, value, units)
        list = steps(value)
        return EMPTY if list.empty?
        return with_unit(segment_text(row, list.first, units), row, units) if list.one?

        "#{with_unit(span(row, list, units), row, units)}#{SEGMENT_JOIN}#{list.length} segments"
      end

      def segment_text(row, step, units)
        row.range? ? pair(row, step["v"], units) : number(row, step["v"], units)
      end

      # Lowest to highest across the whole day, so a range-valued schedule
      # spans from its lowest low to its highest high.
      def span(row, list, units)
        numbers = list.flat_map { Array(it["v"]) }.compact.map(&:to_f)
        low = number(row, numbers.min, units)
        high = number(row, numbers.max, units)
        low == high ? low : "#{low}#{RANGE_DASH}#{high}"
      end
    end
  end
end
