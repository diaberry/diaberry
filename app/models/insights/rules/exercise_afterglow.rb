module Insights
  module Rules
    # 18. The low that comes hours after the exercise, not during it.
    #
    # Everybody knows to watch their glucose while they move. The one that
    # catches people is the one that arrives that evening or that night, and it
    # is invisible in a diary because nothing on the page connects a walk at
    # eleven to a low at six. Shares `:presets` with `PresetsThatEndLow`.
    class ExerciseAfterglow < Base
      def self.lane = :lows

      SESSIONS = 4
      AFTER = 8.hours
      SAME_SESSION = 1.hour
      HITS = 2
      LEVER_HITS = 3
      TIMES = 2.0
      TWICE = 2.75
      # Above an order of magnitude the multiple stops being a number anyone
      # can hold. "About 93 times as often" is arithmetically right and says
      # less than the count in front of it.
      RARE = 10.0

      def call
        return nil if sessions.length < SESSIONS
        return nil if hits.length < HITS
        # No quiet days at all is no comparison, so nothing is claimed. Quiet
        # days that never went low is the strongest version of the claim.
        return nil if base.nil?
        return nil unless base.zero? || rate_ratio >= TIMES

        candidate(
          rank: 35 + hits.length * 3,
          dot: :low,
          group: :presets,
          explains: explains_lows?(hits.map { low_after(it[:at]) }),
          title: title,
          body: -> { body },
          ask: say(:ask, k: Words.number(hits.length), n: Words.number(sessions.length))
        )
      end

      # The sessions that ended low first, then the ones that did not, newest
      # within each. Every session newest first would, on real data, put three
      # clear sessions at the top of a list headed "the days behind this",
      # which is the one thing these rows exist not to do.
      def evidence
        return nil if sessions.length < SESSIONS
        ordered = hits.reverse + (sessions - hits).reverse
        sources(:exercise_afterglow, ordered.map { row_for(it) }, counter: counterweight_line)
      end

      private

      # One session an hour at most: a preset stopped and restarted is one
      # walk, not two.
      def sessions
        @sessions ||= context.exercise_adjustments.sort_by { it[:at] }
                             .each_with_object([]) do |entry, kept|
          kept << entry if kept.empty? || entry[:at] - kept.last[:at] > SAME_SESSION
        end
      end

      def low_after(at) = context.lasting_low_between(at + 1, at + AFTER)

      def hits = @hits ||= sessions.select { low_after(it[:at]) }

      # ---- how often it happens anyway --------------------------------------

      # The same eight hours of the clock, on the period's days that held no
      # session at all. Nil when there are none to compare against, which is
      # its own answer rather than a division by zero.
      def base
        return @base if defined?(@base)
        quiet = context.dates - sessions.map { it[:day] }.uniq
        windows = sessions.length * quiet.length
        return @base = nil if windows.zero?

        found = sessions.sum do |session|
          quiet.count { |day| low_after(midnight(day) + session[:minute].minutes) }
        end
        @base = found.to_f / windows
      end

      # Memoised: the baseline asks for a day's midnight once per session, and
      # building a zoned time two thousand times is most of what this rule
      # used to cost.
      def midnight(day)
        @midnight ||= {}
        @midnight[day] ||= context.zones.bounds(day).first
      end

      def rate_ratio = @rate_ratio ||= (hits.length.to_f / sessions.length) / base

      def title
        words = { k: Words.number(hits.length), n: Words.number(sessions.length) }
        # Never on a day without one: there is no ratio to say, only that.
        return say(:title_never, **words) if base.zero?
        return say(:title_rarely, **words) if rate_ratio >= RARE

        words[:times] = rate_ratio < TWICE ? say(:twice) :
                          say(:times, r: Words.number(rate_ratio.round))
        say(:title, **words)
      end

      # ---- the lever --------------------------------------------------------

      # When it arrives, which is the whole point: a low during a walk is a low
      # somebody saw coming.
      def body
        return counterweight_line if hits.length < LEVER_HITS

        minutes = hits.map { ((low_after(it[:at]).start_at - it[:at]) / 60).round }
        say(:body, dur: Words.duration(Stats.median(minutes)))
      end

      def counterweight_line = counterweight(sessions.length - hits.length)

      def row_for(session)
        low = low_after(session[:at])
        return no_low_row(session) if low.nil?

        source_row(session[:day],
                   note: note(:session_low, label: session[:label],
                              t: Words.clock(session[:minute]), t2: Words.clock(low.minute)),
                   meta: meta(:gap, gap: Words.gap(((low.start_at - session[:at]) / 60).round)),
                   focus: low.nadir)
      end

      def no_low_row(session)
        source_row(session[:day],
                   note: note(:session_clear, label: session[:label],
                              t: Words.clock(session[:minute])))
      end
    end
  end
end
