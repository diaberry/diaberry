module Insights
  # What might be why the period went the way it did: the trips and the Therapy
  # changes that fall inside it (SPEC §8.4.1). The summary card says what moved;
  # this is the one grey line that says what else was going on.
  #
  # Two tiny tables and no readings: `zone_periods` (a handful of rows for
  # life) and `therapy_changes`. Only this period's own changes count; a change
  # in the days before it also touches the comparison, but a sentence that says
  # so needs words that are hard to keep honest.
  class PeriodNotes
    # A change the person made. `written_down` is the first time a blank row
    # got a value, which is recording; `origin` and `kept_defaults` are not
    # changes at all.
    CHANGE_KINDS = %w[change app_switched].freeze

    # `Therapy::Sheet.note_the_switch` writes the whole line into the entry's
    # name, and nothing else records which two apps it was.
    SWITCH = /\ASwitched from (?<from>.+) to (?<to>.+)\z/

    # A trip's first and last day, as the time zone screen writes them: the
    # arrival on the clock there, the return on the clock at home.
    Trip = Struct.new(:city, :first, :last)

    def initialize(window, zones: Current.zones)
      @window = window
      @zones = zones
    end

    # The trips that overlap the period, earliest first.
    def trips
      @trips ||= ZonePeriod.trips.to_a.map { trip_of(it) }
                           .select { it.first <= window.end_date && it.last >= window.start_date }
                           .sort_by(&:first)
    end

    # The changes dated inside the period, both ends included.
    def therapy_changes
      @therapy_changes ||= Therapy::Change.where(kind: CHANGE_KINDS, changed_on: window.start_date..window.end_date)
                                          .order(:changed_on, :id).to_a
    end

    # Zero, one or two clauses, trips first, each ready to join into a sentence.
    def clauses
      @clauses ||= [ trip_clause, therapy_clause ].compact
    end

    private

    attr_reader :window, :zones

    def t(key, **vars) = I18n.t("patterns.tldr.notes.#{key}", **vars)

    def trip_of(period)
      Trip.new(period.city, period.starts_at.in_time_zone(period.zone).to_date,
               period.ends_at.in_time_zone(zones.zone_at(period.ends_at)).to_date)
    end

    def trip_clause
      return if trips.empty?

      t("trip", count: trips.length, n: Words.number(trips.length), city: trips.first.city,
        dates: dates(trips.map(&:first).min, trips.map(&:last).max))
    end

    def therapy_clause
      return if therapy_changes.empty?
      return one_change(therapy_changes.first) if therapy_changes.one?

      t("therapy", count: therapy_changes.length, n: Words.number(therapy_changes.length),
        dates: dates(therapy_changes.first.changed_on, therapy_changes.last.changed_on))
    end

    # Named the way the Therapy timeline names it: the setting, or for an app
    # switch the line it already says.
    def one_change(change)
      date = dates(change.changed_on, change.changed_on)
      return t("therapy", count: 1, name: change.setting_name.presence || change.setting_key.to_s, date: date) unless change.kind == "app_switched"

      switch = SWITCH.match(change.setting_name.to_s)
      switch ? t("switched", from: switch[:from], to: switch[:to], date: date) : t("switched_plain", date: date)
    end

    def dates(from, to) = Zones::Words.range(from, to, today: window.today)
  end
end
