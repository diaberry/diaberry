# How long ago the source last said anything, as one of three colours plus the
# case where it has never said anything at all (SPEC §7.2).
#
# Computed on read, never stored: the answer changes with the clock rather than
# with a write, so a stored freshness would be stale by definition. It is
# memoised for the length of one request on `Current.loop_light`, because the
# header asks for it and so does every etag that renders the header.
#
# In Default mode the reading it works from is the newest devicestatus document
# - what the loop itself uploaded - falling back to the newest glucose reading
# for a loop that uploads no devicestatus. In Sidecar it is the newest glucose
# reading and nothing else: there is no loop to report on, the words say
# "newest reading", and the number has to be the one the words name.
module Beacon
  module LoopLight
    # Default mode: the AID uploads to us as it runs. A loop cycle is five
    # minutes, so six is one missed cycle and ten is two.
    AMBER_FROM = 6.minutes
    RED_FROM = 10.minutes

    # Sidecar: nothing arrives *between* polls, so the question is the same one,
    # "has the next delivery arrived?", asked against the cadence that actually
    # delivers. Now that the poll runs every five minutes, that cadence is
    # nearly the loop's own, and the thresholds can be honest again: fifteen
    # minutes is one source cycle plus one poll cycle plus slack, and
    # twenty-five is that gap having happened twice. A phone that stops
    # uploading ambers within a quarter of an hour, the way Default's does.
    SIDECAR_AMBER_FROM = Nightscout::Sync::EVERY * 3
    SIDECAR_RED_FROM = Nightscout::Sync::EVERY * 5

    # `now` is the moment the age was measured from, and the red sentence's
    # "today" is its day: the two have to agree.
    Reading = Struct.new(:state, :last_at, :age_minutes, :sidecar, :now, keyword_init: true) do
      def green? = state == :green
      def amber? = state == :amber
      def red? = state == :red
      def none? = state == :none
      def sidecar? = !!sidecar

      # Whether the numbers on screen are describing a source that has gone
      # quiet, which is what greys the now-pills (SPEC §8.3).
      def stale? = amber? || red?

      def color
        case state
        when :green then "var(--green-500)"
        when :amber then "var(--status-amber)"
        else "var(--coral-500)"
        end
      end

      # The chip in the header: short, because it sits beside the tabs.
      def chip_text = sentence(short: true)

      # The tooltip and the ring's own label: the same sentence with the words
      # spelled out, and in Sidecar the cadence behind them — a number that
      # looks old is only alarming while nobody has said how often it moves.
      def tooltip_text
        text = sentence(short: false)
        return nil if text.nil?
        sidecar? ? "#{text} · Diaberry checks every #{cadence_phrase}" : text
      end

      def aria_text
        text = tooltip_text
        return nil if text.nil?
        # The clock already ends the red sentence with a fact; the others are
        # relative and want the stop.
        red? ? text : "#{text}."
      end

      # Joins every fresh_when that renders the header, so a page whose light
      # has changed colour is never answered from a browser's cache.
      def etag = [ state, age_minutes ]

      # When the source last spoke, in the zone the user is on now and their
      # clock (SPEC §4.4, §4.9), with the date in front once that was an
      # earlier day — "since 14:02" after a quiet night read as this
      # afternoon. Public because the status line says it in its own sentence
      # (SPEC §7.2). A reading built without a `now` is as of now.
      def clock
        at = now || Time.current
        last_at && Clock.moment(last_at, now: at, zone: Current.zones.zone_at(at))
      end

      private

      def cadence_phrase
        minutes = (Nightscout::Sync::EVERY / 60).to_i
        "#{minutes} minute#{"s" unless minutes == 1}"
      end

      def sentence(short:)
        return nil if none?
        sidecar? ? following_sentence(short) : loop_sentence(short)
      end

      # Sidecar has no loop of its own to report on: what happened is that
      # Diaberry read someone else's Nightscout, and saying "Loop" there named
      # a thing that does not exist in this mode. It said "Checked" for a
      # while, over a number that was the reading's age rather than the
      # check's - true about the data, false about the word. The age of the
      # newest reading is the number a person actually wants, so that is what
      # the sentence names.
      def following_sentence(short)
        return "No readings from Nightscout since #{clock}" if red?
        return "Newest reading#{" from Nightscout" unless short} just now" if age_minutes.zero?

        "Newest reading#{" from Nightscout" unless short} #{age_phrase(short)} ago"
      end

      def loop_sentence(short)
        return "Loop hasn't run since #{clock}" if red?
        # The design never shows a zero, and "0 min ago" is the one number a
        # freshness reading should never have to print.
        return "Loop ran just now" if age_minutes.zero?

        "#{green? ? "Loop ran" : "Loop last ran"} #{age_phrase(short)} ago"
      end

      # Minutes while there are minutes to say. At both modes' thresholds a
      # green or amber light is always minutes old, so the hours branch is for
      # an operator who slowed the schedule down by hand (SPEC §5.5): past an
      # hour, "412 minutes ago" stops being a number anyone reads as a
      # duration.
      def age_phrase(short)
        if age_minutes < 60
          # "min" is what the chip has room for and it does not pluralise; the
          # tooltip has room for the word.
          return short ? "#{age_minutes} min" : "#{age_minutes} minute#{"s" unless age_minutes == 1}"
        end

        hours = (age_minutes / 60.0).floor
        short ? "#{hours} h" : "#{hours} hour#{"s" unless hours == 1}"
      end
    end

    class << self
      def current(now: Time.current, user: Current.user)
        sidecar = !!user&.sidecar?
        last_at = (newest_devicestatus_at unless sidecar) || GlucoseReading.maximum(:measured_at)
        return Reading.new(state: :none, sidecar: sidecar) if last_at.nil?

        elapsed = now - last_at
        Reading.new(state: state_for(elapsed, sidecar: sidecar), last_at: last_at, sidecar: sidecar,
                    now: now, age_minutes: (elapsed / 60).floor.clamp(0, Float::INFINITY).to_i)
      end

      private

      def state_for(elapsed, sidecar:)
        red_from = sidecar ? SIDECAR_RED_FROM : RED_FROM
        amber_from = sidecar ? SIDECAR_AMBER_FROM : AMBER_FROM

        return :red if elapsed >= red_from
        return :amber if elapsed >= amber_from
        :green
      end

      def newest_devicestatus_at = RingBuffer.newest_recorded_at
    end
  end
end
