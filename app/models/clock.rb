# The only place a time of day becomes a string (SPEC §4.9).
#
# Everything underneath is a minute of the local day or a UTC timestamp, and
# stored schedule times stay "HH:MM" on a 24-hour clock. What changes is only
# what a person reads, the way `Glucose::Units` does it for glucose. The
# browser has the same rules in `controllers/clock.js`; the two must agree.
#
# 12-hour: "7:05 am" — no leading zero, a space, lowercase, never dotted (a
# full stop would end a Patterns sentence, SPEC §9).
# 24-hour: "07:05" — always padded, never a meridiem.
module Clock
  H12 = "12h".freeze
  H24 = "24h".freeze
  ALL = [ H12, H24 ].freeze

  # What the two choices are called, under an example of each (Profile and
  # the onboarding units screen).
  NAMES = { H12 => "12-hour clock", H24 => "24-hour clock" }.freeze

  DAY = 1440

  # A schedule start as it is stored (SPEC §8.11.3): "HH:MM", 24-hour, the
  # pattern `Therapy::Input` accepts. The one kind of time this module reads.
  STORED = /\A([01]\d|2[0-3]):[0-5]\d\z/

  # The Therapy picker's step. Loop and Trio schedule in half hours and
  # AndroidAPS by the hour, so a half-hour list offers every start they take.
  GRID = 30

  class << self
    # Minute of the local day -> "7:05 am" / "07:05".
    def time(minute, format: Current.clock)
      hour, minute = wrap(minute).divmod(60)
      return "%02d:%02d" % [ hour, minute ] if format == H24
      "#{bare(hour, minute)} #{meridiem(hour)}"
    end

    # A whole hour, 0..24: "2 am" / "02:00".
    def hour(h, format: Current.clock)
      return time(h * 60, format: format) if format == H24
      "#{twelve(h)} #{meridiem(h)}"
    end

    # A run of time, as the adjustment pills write it: "5:20 – 6:50 pm", with
    # the meridiem once when both ends share it — twice is a word the reader
    # does not need twice. 24-hour has nothing to share: "17:20 – 18:50".
    def span(from, to, format: Current.clock)
      return "#{time(from, format: format)} – #{time(to, format: format)}" if format == H24

      first = wrap(from).divmod(60)
      same = meridiem(first.first) == meridiem(wrap(to) / 60)
      "#{same ? bare(*first) : time(from, format: format)} – #{time(to, format: format)}"
    end

    # The two ends of "between X and Y", the same rule for whole hours:
    # ["2", "5 am"], ["11 am", "1 pm"], ["02:00", "05:00"].
    def hour_pair(from, to, format: Current.clock)
      last = hour(to, format: format)
      return [ hour(from, format: format), last ] if format == H24
      [ meridiem(from) == meridiem(to) ? twelve(from).to_s : hour(from, format: format), last ]
    end

    # The daily charts' axis, every three hours (SPEC §8.3).
    def hour_labels(format: Current.clock) = (0...24).step(3).map { hour(it, format: format) }

    # A moment the reader has to place, as the red loop light says it (SPEC
    # §7.2): the time alone when it is today, "22 Sep, 14:02" when it was an
    # earlier day, and "22 Sep 2025, 14:02" an earlier year. A date rather
    # than "yesterday", which a page left open past midnight would make
    # wrong. Today is `now`'s date in `zone` — never UTC's, which puts the
    # hour after local midnight on the wrong side of it.
    #
    # The one place this module writes a date, on purpose: a time with no day
    # after a quiet night reads as this afternoon. Dates everywhere else are
    # not a clock's business.
    def moment(at, now:, zone:, format: Current.clock)
      local = at.in_time_zone(zone)
      today = now.in_time_zone(zone).to_date
      clock = time(local.hour * 60 + local.min, format: format)
      return clock if local.to_date == today

      date = I18n.l(local.to_date, format: local.year == today.year ? "%-d %b" : "%-d %b %Y")
      "#{date}, #{clock}"
    end

    # The Therapy schedule editor's list: every half hour, plus every start this
    # schedule already holds, as [label, stored] pairs in the order of the day
    # (SPEC §8.11.3). A stored "07:15" that were not on the list would be
    # replaced by whatever the browser showed first, and saving would change
    # somebody's basal without their touching it — so it is always an option.
    def options(extra: [], format: Current.clock)
      grid = (0...DAY).step(GRID).map { "%02d:%02d" % it.divmod(60) }
      (grid + Array(extra).grep(STORED)).uniq.sort.map { [ time(minute_of(it), format: format), it ] }
    end

    # A stored start to a minute of the day: "07:30" -> 450.
    def minute_of(stored)
      hours, minutes = stored.to_s.split(":").map(&:to_i)
      hours.to_i * 60 + minutes.to_i
    end

    # Which clock a new account is offered first (SPEC §8.1): 24-hour for a
    # European timezone, 12-hour for anything else, a missing zone included.
    # Only the button that starts pressed — the person confirms it. The
    # migration that added `users.clock` applies the same rule to accounts
    # that existed before, in SQL; change one and change the other.
    def guess(timezone) = timezone.to_s.start_with?("Europe/") ? H24 : H12

    private

    # A minute past the end of the day wraps round to the next one, but
    # exactly 1440 is the end of this one: a part of the day that runs to
    # midnight ends there, "12:00 am" or "24:00", rather than starting over.
    def wrap(minute)
      minute = minute.to_i
      minute == DAY ? DAY : minute % DAY
    end

    def twelve(hour)
      display = hour.to_i % 12
      display.zero? ? 12 : display
    end

    def bare(hour, minute) = "#{twelve(hour)}:#{'%02d' % minute}"

    # 24 is am: midnight closing a window is the same midnight that opens the
    # next one.
    def meridiem(hour) = hour.to_i % 24 < 12 ? "am" : "pm"
  end
end
