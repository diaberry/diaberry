module Zones
  # What a save, a removal or an undo in the time zone window does (SPEC
  # §3.23, §8.8): write the rows, then file again the days they reach. Up to
  # 92 days — any ordinary trip, a recent move — that happens before the
  # page comes back; past that it is a job, and Profile says so meanwhile
  # (D10). The same 92-day bound as SPEC §11.
  #
  # Rows only; no reading's time is ever touched, so every change here can
  # be undone by another.
  module Change
    INLINE = 92.days
    REFILING = "zones:refiling".freeze

    class << self
      # Returns the saved row, or nil when the draft is not ready.
      def save(draft, user: Current.user)
        attributes = draft.attributes
        return nil if attributes.nil?

        before = draft.period&.then { [ it.starts_at, it.ends_at ] }
        period = ZonePeriod.transaction do
          if attributes[:kind] == "home"
            move!(attributes, draft.trip_during_move, user)
          elsif draft.edit?
            draft.period.tap { it.update!(attributes.except(:zone, :city)) }
          else
            ZonePeriod.create!(attributes)
          end
        end

        stretch = [ period.starts_at, period.ends_at || Time.current, *before ].compact
        refile(stretch.min, stretch.max, user)
        period
      end

      def remove_trip(period, user: Current.user)
        period.destroy!
        refile(period.starts_at, period.ends_at, user)
      end

      # Only the latest move can be undone: the home before it is home again,
      # from that moment on.
      def undo_move(period, user: Current.user)
        homes = ZonePeriod.homes.to_a.sort_by { it.starts_at || Time.at(0) }
        return false unless period.home? && period == homes.last && homes.length > 1

        ZonePeriod.transaction do
          period.destroy!
          user.update!(timezone: homes[-2].zone)
        end
        refile(*[ period.starts_at, Time.current ].minmax, user)
        true
      end

      def refiling? = Rails.cache.read(REFILING).present?

      def refiled! = Rails.cache.delete(REFILING)

      private

      # A move is a new home from its moment on, and `users.timezone` follows
      # it (SPEC §3.1). A trip still running then ends there (D5).
      def move!(attributes, running, user)
        running&.update!(ends_at: attributes[:starts_at], end_minute: attributes[:start_minute])
        home = ZonePeriod.create!(attributes)
        user.update!(timezone: home.zone)
        home
      end

      def refile(from, to, user)
        if to - from <= INLINE
          Refile.new(from, to, user: user).run
        else
          Rails.cache.write(REFILING, true, expires_in: 1.hour)
          RefileDaysJob.perform_later(from.utc.iso8601, to.utc.iso8601)
        end
      end
    end
  end
end
