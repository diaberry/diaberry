# How long ago the loop last said anything, as one of three colours plus the
# case where it has never said anything at all (SPEC §7.2).
#
# Computed on read, never stored: the answer changes with the clock rather than
# with a write, so a stored freshness would be stale by definition. It is
# memoised for the length of one request on `Current.loop_light`, because the
# header asks for it and so does every etag that renders the header.
#
# The reading it works from is the newest devicestatus document - what the loop
# itself uploaded - falling back to the newest glucose reading, for a loop that
# uploads no devicestatus and for Sidecar, where devicestatus arrives six hours
# late if it arrives at all.
module Beacon
  module LoopLight
    # Green under six minutes, amber from six, red from ten. A loop cycle is
    # five minutes, so six is one missed cycle and ten is two.
    AMBER_FROM = 6.minutes
    RED_FROM = 10.minutes

    Reading = Struct.new(:state, :last_at, :age_minutes, keyword_init: true) do
      def green? = state == :green
      def amber? = state == :amber
      def red? = state == :red
      def none? = state == :none

      # Whether the numbers on screen are describing a loop that has gone quiet,
      # which is what greys the now-pills (SPEC §8.3).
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

      # The tooltip and the ring's own label: the same sentence with the word
      # spelled out.
      def tooltip_text = sentence(short: false)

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

      # The wall-clock time the loop last spoke, in the user's own zone. Public
      # because the status line says it in its own sentence (SPEC §7.2).
      def clock = last_at&.in_time_zone(Current.timezone)&.strftime("%H:%M")

      private

      # Red names the clock rather than a duration: past ten minutes the
      # question stops being "how long" and becomes "since when".
      def sentence(short:)
        return nil if none?
        return "Loop hasn't run since #{clock}" if red?
        # The design never shows a zero, and "0 min ago" is the one number a
        # freshness reading should never have to print.
        return "Loop ran just now" if age_minutes.zero?

        # "min" is what the chip has room for and it does not pluralise; the
        # tooltip has room for the word.
        unit = short ? "min" : "minute#{"s" unless age_minutes == 1}"
        "#{green? ? "Loop ran" : "Loop last ran"} #{age_minutes} #{unit} ago"
      end
    end

    class << self
      def current(now: Time.current)
        last_at = newest_devicestatus_at || GlucoseReading.maximum(:measured_at)
        return Reading.new(state: :none) if last_at.nil?

        elapsed = now - last_at
        Reading.new(state: state_for(elapsed), last_at: last_at,
                    age_minutes: (elapsed / 60).floor.clamp(0, Float::INFINITY).to_i)
      end

      private

      def state_for(elapsed)
        return :red if elapsed >= RED_FROM
        return :amber if elapsed >= AMBER_FROM
        :green
      end

      # TODO(P3-T3): the ring buffer table arrives with the write door. Drop
      # this guard and call DeviceStatusDocument.maximum(:recorded_at) directly
      # when it does.
      def newest_devicestatus_at
        return nil unless defined?(DeviceStatusDocument)
        DeviceStatusDocument.maximum(:recorded_at)
      end
    end
  end
end
