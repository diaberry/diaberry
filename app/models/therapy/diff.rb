module Therapy
  # What changed, in the words the timeline uses (SPEC §8.11.7, §8.11.4).
  #
  # Computed at render time from the values the entry stored, never read out of
  # a text column — so a change of display unit, or a fix to a piece of copy,
  # reaches an entry written a year ago.
  #
  # **A schedule change is never old → new.** It is a segment's value changed,
  # a start time moved, a segment added, or a segment removed — or several at
  # once. The most clinically important changes would otherwise be the least
  # legible ones: "0.70 · 0.85 · 0.80 · 0.90 · 0.85 · 0.75 → 0.70 · 0.85 ·
  # 0.80 · 0.90 · 0.85 · 0.80" says nothing at all.
  module Diff
    ARROW = "→".freeze
    MOVED = "start moved".freeze

    class << self
      # The one line beside the setting's name. `first_write:` is the case
      # where a blank row got a value after tracking began — there is no old
      # value to point at, so it says what was written down instead.
      #
      # `shipped:` names the app when the number being moved off was the app's
      # own, filled in by Diaberry and never confirmed: **"Trio's 1.2 → 1.4"**
      # rather than "1.2 → 1.4", which states the old number as a fact about
      # the user's therapy when it was only ever our guess (SPEC §8.11.4).
      # Never on a schedule: every schedule is class one, so the app ships
      # nothing for it and there is no default to move off.
      def delta(row, old, new, units: nil, first_write: false, shipped: nil)
        return "written down as #{Value.format(row, new, units: units)}" if first_write

        if row.schedule?
          segment_delta(row, old, new, units: units)
        else
          "#{"#{shipped}'s " if shipped}#{Value.bare(row, old, units: units)} #{ARROW} " \
            "#{Value.format(row, new, units: units)}"
        end
      end

      # The lines rendered underneath, one per changed segment. Empty for
      # anything but a schedule, and empty for a schedule whose delta already
      # says the whole story in one line.
      def lines(row, old, new, units: nil)
        return [] unless row.schedule?

        found = segment_lines(row, old, new, units: units)
        found.length > 1 ? found : []
      end

      private

      def segment_delta(row, old, new, units:)
        found = segment_lines(row, old, new, units: units)
        return found.first if found.one?
        return "#{found.length} segments changed" if found.length > 1

        # Nothing the reader could see moved, which `record!` refuses to save —
        # so this is only reachable for an entry written before that rule.
        Value.format(row, new, units: units)
      end

      # One line per change, in the order of the times they concern.
      def segment_lines(row, old, new, units:)
        was = Value.steps(old)
        now = Value.steps(new)
        by_old = was.index_by { it["t"] }
        by_new = now.index_by { it["t"] }

        found = changed(row, now, by_old, units)
        gone = was.reject { by_new.key?(it["t"]) }
        fresh = now.reject { by_old.key?(it["t"]) }
        found += moved(row, gone, fresh, units)
        found += gone.map { [ it["t"], removed_line(row, it, units) ] }
        found += fresh.map { [ it["t"], added_line(row, it, units) ] }

        found.sort_by(&:first).map(&:last)
      end

      # `07:30 · 5.3 → 5.0 mmol/L` — a value that moved at a time both lists
      # hold. Compared as the reader would see it, so a hundredth of a mg/dL
      # that rounds to the same number is not a change.
      def changed(row, now, by_old, units)
        now.filter_map do |step|
          previous = by_old[step["t"]]
          next if previous.nil?
          next if same_segment?(row, previous["v"], step["v"], units)

          [ step["t"],
            "#{at(step['t'])} · #{Value.segment(row, previous['v'], units: units, with_unit: false)} " \
            "#{ARROW} #{Value.segment(row, step['v'], units: units)}" ]
        end
      end

      # `07:30 → 08:00 · start moved`. A segment whose value is unchanged and
      # whose boundary moved is one edit, not a removal and an addition —
      # which is what the user actually did, and reads as one line rather than
      # two that look like a rewrite. Both lists are shrunk in place, so
      # whatever is left over really was added or removed.
      def moved(row, gone, fresh, units)
        gone.dup.filter_map do |departed|
          arrival = fresh.find { same_segment?(row, departed["v"], it["v"], units) }
          next if arrival.nil?

          gone.delete(departed)
          fresh.delete(arrival)
          [ departed["t"], "#{at(departed['t'])} #{ARROW} #{at(arrival['t'])} · #{MOVED}" ]
        end
      end

      def added_line(row, step, units)
        "added #{at(step['t'])} · #{Value.segment(row, step['v'], units: units)}"
      end

      def removed_line(row, step, units)
        "removed #{at(step['t'])} · #{Value.segment(row, step['v'], units: units)}"
      end

      # A stored start ("07:30", always 24-hour — SPEC §8.11.3) as the reader
      # sees it. Sorting and matching stay on the stored string; only the line
      # goes through `Clock` (SPEC §4.9), still on the 24-hour clock this
      # history has always been written in.
      def at(stored)
        hours, minutes = stored.to_s.split(":").map(&:to_i)
        Clock.time(hours.to_i * 60 + minutes.to_i, format: Clock::H24)
      end

      def same_segment?(row, one, other, units)
        Value.segment(row, one, units: units) == Value.segment(row, other, units: units)
      end
    end
  end
end
