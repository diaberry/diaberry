module Zones
  # One date as the day view draws it (SPEC §8.3): how long it lasted, where
  # the clock changed inside it, and what the clock read at every elapsed
  # minute. A Ruby port of the design's `tzDay`; its copy is under `zones.day`
  # in en.yml.
  #
  # The day view draws on **elapsed** minutes — 0 at the moment the date began,
  # `length` at the moment the next one did — and writes **clock** minutes.
  # On an ordinary day the two are the same number and nothing here shows.
  class Day
    # A clock change inside the date. `kind` is :flight, :home (a flight
    # home), :move, :summer or :winter, and is also the icon.
    Jump = Data.define(:elapsed, :shift, :kind, :kind_label, :title, :when_text, :rows)

    # An hour label on the axis, and its `+1`/`−1` when the clock there was on
    # another date than the day's own.
    Tick = Data.define(:elapsed, :label, :sup, :sup_title)

    STEPS = [ [ 1800, 180 ], [ 2400, 240 ] ].freeze
    WIDE_STEP = 360
    # A tick this close to the day's end would sit on top of the next day's
    # first one, in the design as here.
    TICK_MARGIN = 30

    attr_reader :date, :first, :last, :length

    def initialize(timeline, date)
      @timeline = timeline
      @date = date
      @first, @last = timeline.bounds(date)
      @length = ((@last - @first) / 60).round
      @midnight = (date - Timeline::EPOCH).to_i * Timeline::DAY
    end

    # A date the clock jumped over: the date line, eastward.
    def zero? = length.zero?

    # One offset from end to end: drawn exactly as a day always was.
    def ordinary? = !zero? && jump.nil?

    # Minutes since the date began, for a moment on it.
    def elapsed(time) = ((time - first) / 60).floor

    # What the wall clock read at an elapsed minute, in minutes from this
    # date's own midnight: 1440 at the end of an ordinary day, negative while
    # a clock still shows the day before. `Clock.time` wraps it.
    def wall_at(elapsed)
      segment = segments.reverse_each.find { it.first <= elapsed } || segments.first
      segment.last + (elapsed - segment.first)
    end

    # `[elapsed_start, wall_start]` per stretch of one offset.
    def segments
      @segments ||= begin
        start = first.to_i
        list = [ [ 0, wall(start, @timeline.offset_run(start).first) ] ]
        changes.each do |at, _, after|
          next if at == start
          list << [ (at - start) / 60, wall(at, after) ]
        end
        list
      end
    end

    # ---- the jump ---------------------------------------------------------

    def jump
      return @jump if defined?(@jump)
      @jump = zero? || changes.empty? ? nil : build_jump
    end

    # The design's ticks: every three hours up to a 30-hour day, every four
    # up to 40, every six past that, each labelled with the clock it read.
    def ticks
      step = STEPS.find { |limit, _| length <= limit }&.last || WIDE_STEP
      (0...[ 1, length - TICK_MARGIN ].max).step(step).map do |minute|
        wall = wall_at(minute)
        offset = wall.div(Clock::DAY)
        Tick.new(elapsed: minute, label: hour_label(wall % Clock::DAY),
                 sup: sup(offset), sup_title: offset.zero? ? nil : I18n.t("zones.day.#{offset.positive? ? 'tick_after' : 'tick_before'}"))
      end
    end

    # "You were in Tokyo this day": the city of a trip the whole date was on.
    # Not on the day of the flight, which has its marker instead.
    def trip_city
      return nil if zero? || (jump && %i[summer winter].exclude?(jump.kind))
      stretch = @timeline.stretch_at(first)
      stretch.city if stretch.kind == :trip
    end

    # For the scrub (SPEC §8.3): the segments, the length, and the dates the
    # clock might read other than this one, so "9:00 pm · 1 Jan" can be
    # written without a request.
    def scrub
      { length: length, segments: segments,
        dates: [ -1, 1, 2 ].to_h { [ it, short(date + it) ] } }
    end

    # ---- the zero day -------------------------------------------------------

    def previous_date = local_date(first.to_i - 1)
    def next_date = local_date(first.to_i)

    def zero_title = I18n.t("zones.day.zero_title", date: short(date))

    def zero_text
      I18n.t("zones.day.zero_text", previous: short(previous_date), next: short(next_date))
    end

    private

    def changes = @changes ||= @timeline.changes_between(first.to_i, last.to_i)

    def wall(epoch, offset) = (epoch + offset - @midnight).div(60)

    def local_date(epoch)
      at = Time.at(epoch)
      at.in_time_zone(@timeline.zone_at(at)).to_date
    end

    def short(day) = I18n.l(day, format: "%-d %b")

    def hour_label(minute) = (minute % 60).zero? ? Clock.hour(minute / 60) : Clock.time(minute)

    def sup(offset)
      return nil if offset.zero?
      offset.positive? ? "+#{offset}" : "−#{-offset}"
    end

    # A day with a flight and summer time both shows the flight (D14).
    def build_jump
      at, before, after = changes.find { @timeline.event_at(it.first) } || changes.first
      event = @timeline.event_at(at)
      shift = (after - before) / 60
      kind = if event&.flight? then event.home? ? :home : :flight
      elsif event then :move
      else shift.positive? ? :summer : :winter
      end

      Jump.new(elapsed: (at - first.to_i) / 60, shift: shift, kind: kind,
               kind_label: I18n.t("zones.day.kind.#{kind == :home ? 'home' : kind}"),
               title: event ? I18n.t("zones.day.title.place", city: event.after.city) : I18n.t("zones.day.title.#{kind}"),
               when_text: when_text(at, before, after),
               rows: rows(at, before, after, shift, event))
    end

    # "08:00 became 14:00", "… the day before", "… on 2 Jan". At the very end
    # of the day a clock that read midnight is called Midnight: "00:00 became
    # …" would read as the start of this day.
    def when_text(at, before, after)
      was = (at + before).div(60)
      now = (at + after).div(60)
      from = was % Clock::DAY
      midnight = at == last.to_i && from.zero?
      label = midnight ? I18n.t("zones.day.midnight") : Clock.time(from)
      to_day = now.div(Clock::DAY)
      from_day = (midnight ? was - 1 : was).div(Clock::DAY)
      words = { from: label, to: Clock.time(now % Clock::DAY) }

      if to_day == from_day then I18n.t("zones.day.when", **words)
      elsif to_day < from_day then I18n.t("zones.day.when_before", **words)
      else I18n.t("zones.day.when_on", **words, date: short(Timeline::EPOCH + to_day))
      end
    end

    def rows(at, before, after, shift, event)
      at_end = at == last.to_i
      at_start = at == first.to_i && !at_end
      to_day = Timeline::EPOCH + (at + after).div(60).div(Clock::DAY)
      direction = shift.positive? ? "forward" : "back"

      rows = [ [ t("clocks"), t(direction, shift: shift_text(shift.abs)) ],
               [ t("length"), t("hours", hours: hours_text) ] ]
      rows << [ t("before"), t("before_value", city: event.before.city) ] if event
      rows << [ t("skipped"), short(date + 1) ] if at_end && to_day > date + 1
      rows << [ t("next"), t("next_value", date: short(to_day)) ] if at_end
      rows << [ t("started"), t("started_value") ] if at_start
      rows << [ t("date"), t("date_value", date: short(date)) ] if to_day < date
      rows
    end

    def t(key, **vars) = I18n.t("zones.day.rows.#{key}", **vars)

    # "7 h", "3 h 30 min", "30 min".
    def shift_text(minutes)
      hours, mins = minutes.divmod(60)
      return I18n.t("zones.day.shift.both", h: hours, m: mins) if hours.positive? && mins.positive?
      return I18n.t("zones.day.shift.hours", h: hours) if hours.positive?
      I18n.t("zones.day.shift.minutes", m: mins)
    end

    # To a tenth of an hour, and no ".0": "23", "20.5".
    def hours_text
      tenths = (length / 6.0).round
      (tenths % 10).zero? ? (tenths / 10).to_s : format("%.1f", tenths / 10.0)
    end
  end
end
