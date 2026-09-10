module Nightscout
  # One extra look at Nightscout, timed to the reading that is due next
  # (SPEC §5.5).
  #
  # A sensor reads every five minutes at its own fixed offset, and the poll
  # runs every five minutes at the server's: `*/5` on the wall clock. Two
  # five-minute cycles hold a constant phase, so whatever gap there is between
  # "the reading landed" and "Diaberry looked" is the gap a person sees at
  # every single poll, for as long as the sensor keeps its rhythm. Unlucky by
  # forty seconds means every reading is picked up nearly five minutes old and
  # shown at five to nine minutes, forever.
  #
  # The chase breaks the lock without touching the cron. A run that lands a
  # new reading knows when the next one is due — five minutes after it, plus
  # the time a phone takes to upload — and asks for one more sync then. A chase
  # that finds nothing tries again a minute later, twice, and then stands down:
  # the cron is still running every five minutes underneath and is what catches
  # a sensor that skipped a reading, so the chase never has to. With the
  # retries and the cron removed this is exactly the poll it sits on top of,
  # and that is the design: the worst case is today's behaviour, never worse.
  #
  # The only state is one small marker in the cache: when the pending chase is
  # due, how many in a row have come back empty, and the newest reading the
  # last one saw. It is what stops the cron and a chase both scheduling one
  # for the same reading. A lost marker costs at most one duplicate chase, and
  # the job's semaphore serialises even that.
  class Chase
    KEY = "nightscout:chase"

    # How long after its sensor timestamp a reading is typically in Nightscout:
    # a few seconds over Bluetooth, the loop's own run, then the upload. A
    # phone that takes longer costs one retry a cycle rather than a miss.
    SLACK = 45.seconds

    # Nothing there yet — the phone is slow this cycle, or the sensor skipped
    # one. Two more looks a minute apart reach two and three quarter minutes
    # past due; past that the cron is nearer than another retry.
    RETRY_AFTER = 1.minute
    RETRIES = 2

    class << self
      # What the run that just finished asks: when should Diaberry look again
      # before the cron does? A time, or nil when the cron is the right answer.
      # Writes the marker either way, so the next run compares against this one.
      def plan!(now: Time.current)
        newest = GlucoseReading.maximum(:measured_at)
        return record!(nil, attempts: 0, newest_at: nil) if newest.nil?

        marker = read
        return nil if pending?(marker, now)

        if newer?(newest, marker)
          # Never sooner than a minute from now: a reading that only reached
          # Nightscout late says the next one will be late too, and asking for
          # it the moment it is nominally due finds nothing.
          due = [ newest + Sync::EVERY + SLACK, now + RETRY_AFTER ].max
          record!(due, attempts: 0, newest_at: newest)
        else
          attempts = marker.fetch(:attempts, 0) + 1
          due = attempts <= RETRIES ? now + RETRY_AFTER : nil
          record!(due, attempts: attempts, newest_at: newest)
        end
      end

      # The pending chase is the run that is starting, so it is pending no
      # longer — whatever it goes on to find.
      def begin!
        marker = read
        return if marker.nil?

        Rails.cache.write(KEY, marker.merge(due_at: nil))
      end

      # When the pending chase is due, or nil when none is on its way.
      def due_at(now: Time.current)
        marker = read
        pending?(marker, now) ? Time.zone.at(marker[:due_at]) : nil
      end

      def clear! = Rails.cache.delete(KEY)

      private

      def pending?(marker, now)
        marker.present? && marker[:due_at].present? && marker[:due_at] > now.to_f
      end

      def newer?(newest, marker)
        marker.nil? || marker[:newest_at].nil? || newest.to_f > marker[:newest_at]
      end

      # Times go in as floats: the cache's serialiser is not something this
      # should have an opinion about, and a number survives all of them.
      def record!(due, attempts:, newest_at:)
        Rails.cache.write(KEY, { due_at: due&.to_f, attempts: attempts, newest_at: newest_at&.to_f })
        due
      end

      def read
        marker = Rails.cache.read(KEY)
        marker.is_a?(Hash) ? marker.symbolize_keys : nil
      end
    end
  end
end
