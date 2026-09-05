module Patterns
  # One row in "What I'm trying" (SPEC §8.4.3). While a run is going the row
  # shows progress and nothing else — no half-time verdict, because a
  # three-day trend is noise and showing one would invite people to give up on
  # a change before it could have worked.
  #
  # Once it has an answer, the row says both numbers, and — where the interval
  # could not settle it — how many of a hundred replays came out ahead and what
  # would settle it. A verdict that cannot be a result still has to say
  # something.
  class ExperimentRow
    # The three that lean rather than conclude.
    SO_FAR = %w[better_so_far lower_so_far coin_toss].freeze

    # Height in pixels per point of time in range; a missing number still draws
    # a stub, so the pair reads as a pair.
    BAR_SCALE = 0.36
    BAR_MIN = 5

    Bar = Struct.new(:label, :caption, :height, :fill, :tone, keyword_init: true)

    attr_reader :experiment

    delegate :id, :text, :note, :days, :window, :verdict, :progress, :ring_offset,
             :started_on, :end_on, :decided_on, to: :experiment

    def initialize(experiment, open: false, editing: false)
      @experiment = experiment
      @open = open
      @editing = editing
    end

    def open? = @open || editing?
    def editing? = @editing
    def running? = verdict.nil?
    def so_far? = SO_FAR.include?(verdict)

    def badge = t("badges.#{running? ? 'running' : verdict}")

    # The atom in its progress ring while it runs; a mark per verdict after.
    def mark = running? ? "running" : verdict

    def line
      return running_meta if running?
      bundled? ? "#{verdict_line} #{bundle_suffix}" : verdict_line
    end

    def note_line = note.presence && t("why", note: note)

    # The two columns on a decided row. Nothing to compare draws neither.
    def bars
      return [] if running? || before_pct.nil? || since_pct.nil?
      [ bar(before_pct, t("before"), fill: "var(--warm-200)", tone: :quiet),
        bar(since_pct, t("since"), fill: since_fill, tone: since_tone) ]
    end

    # Symbols, not paths: which routes these are is the view's business.
    def action_keys
      return %i[edit stop] if running?
      keys = [ :archive ]
      keys << :ask if ask?
      keys << :longer if experiment.next_length
      keys
    end

    # Never on a verdict that went well — there is nothing to ask about a
    # change that worked — and never on one whose numbers are missing.
    def ask?
      return false if %w[working better_so_far].include?(verdict)
      before_pct.present? && since_pct.present?
    end

    def ask
      t("verdict_ask", text: text.sub(/\A./) { it.downcase }, phrase: phrase,
                       window: Experiment::WINDOWS.fetch(window)[:chip],
                       before: before_pct.round, since: since_pct.round)
    end

    private

    def data = experiment.verdict_data || {}

    def before_pct = data["before_pct"]
    def since_pct = data["since_pct"]

    def your = Experiment::WINDOWS.fetch(window)[:your]
    def phrase = Experiment::LENGTHS.fetch(days)[:phrase]

    def bundled? = experiment.bundled?

    def running_meta
      t("running_meta", n: progress, days: days, your: your,
                        end: I18n.l(end_on, format: "%-d %B"))
    end

    def verdict_line
      return blocked_line if verdict == "unclear"
      t("lines.#{verdict}", **line_vars)
    end

    def line_vars
      vars = { your: your, phrase: phrase, phrase_cap: Insights::Words.cap(phrase),
               before: before_pct&.round, since: since_pct&.round }
      return vars unless so_far?
      ahead = data["ahead_pct"].to_i
      vars.merge(ahead: ahead, behind: 100 - ahead, settle: settle)
    end

    # What run length would settle it, or the admission that none would.
    def settle
      length = data["settles_days"]
      return t("settle.none") if length.nil?
      t("settle.next", settle_phrase: Experiment::LENGTHS.fetch(length)[:phrase])
    end

    # The two states where the honest answer is "this one cannot be judged".
    def blocked_line
      if data["reason"] == "collision"
        t("lines.unclear_collision", other: collided_text)
      else
        t("lines.unclear_sensor",
          cov: [ data["coverage_before"], data["coverage_since"] ].compact.min)
      end
    end

    def collided_text
      Experiment.kept.find_by(id: data["collided_with"])&.text.to_s
    end

    def bundle_suffix
      t("bundle_suffix", n: Insights::Words.number(Array(experiment.therapy_change_ids).length))
    end

    def bar(pct, caption, fill:, tone:)
      Bar.new(label: pct.nil? ? "—" : "#{pct.round}%", caption: caption,
              height: pct.nil? ? BAR_MIN : [ BAR_MIN, (pct * BAR_SCALE).round ].max,
              fill: fill, tone: tone)
    end

    def since_fill = verdict == "working" ? "var(--green-500)" : "var(--warm-200)"

    def since_tone
      case verdict
      when "working" then :good
      when "other" then :warn
      else :quiet
      end
    end

    def t(key, **vars) = I18n.t("patterns.experiments.#{key}", **vars)
  end
end
