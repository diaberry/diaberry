module Patterns
  # The whole tab as text, for reading real data before anyone else does
  # (SPEC §8.4). It builds exactly what `PatternsController#show` builds — the
  # same window, the same context, the same card, the same engine with the same
  # mutes, the same experiment rows — so what it prints is what the page would
  # say, not a second opinion about it.
  #
  # Read-only, and refused in production by the task that calls it.
  class Preview
    RULE = ("─" * 68).freeze

    def self.window_for(length: nil, start: nil, today: Current.today)
      Window.from_params({ length: length, start: start }.compact_blank, today: today)
    end

    def initialize(window, user: Current.user)
      @window = window
      @user = user
    end

    def to_s
      [ heading, card, patterns, experiments ].compact.join("\n")
    end

    private

    attr_reader :window, :user

    def heading
      "#{RULE}\n#{window.label} · #{window.start_date} to #{window.end_date}\n#{RULE}"
    end

    # ---- the card (§8.4.1) ------------------------------------------------

    def card
      # The same order the controller uses: the rows decide whether the card
      # says its lows sentence.
      tldr = Insights::Tldr.new(context)
      return "\n(no readings in this period)\n" unless tldr.any?

      lines = [ "", "  #{tldr.pill&.upcase || '— no word —'}  (#{tldr.state})",
                "  #{tldr.headline}" ]
      lines << "  #{tldr.notes}" if tldr.notes.present?
      lines << "  #{tldr.facts}" if tldr.facts.present?
      lines += [ "", "  #{tldr.parts.map { number_line_part(it) }.join(' · ')}" ]
      lines.join("\n")
    end

    # "84% in range ↓8": the page draws the arrow, a terminal types it.
    def number_line_part(part)
      move = part.delta && "#{part.up? ? '↑' : '↓'}#{part.delta.abs}"
      [ part.value, part.label, move ].compact.join(" ")
    end

    # ---- what's true right now (§8.4.2) -----------------------------------

    def insights
      @insights ||= engine.shown
    end

    def engine = @engine ||= Insights::Engine.new(context, **PatternMute.standing)

    def patterns
      return "\n#{section('What\'s true right now')}\n  (nothing stands out)\n" if insights.empty? && engine.rest.empty?

      [ "", section("What's true right now"),
        *insights.flat_map { pattern_lines(it) }, *more_line ].join("\n")
    end

    def more_line
      count = engine.rest.length
      return [] if count.zero?
      [ "", "  #{I18n.t('patterns.more.count', count: count, m: Insights::Words.cap(Insights::Words.number(count)))}" ]
    end

    def pattern_lines(candidate)
      lines = [ "", "  • #{candidate.title}", "    #{candidate.body}" ]
      evidence = candidate.evidence
      return lines if evidence.nil?

      lines << "    #{evidence.lead.upcase}"
      evidence.shown.each { lines << "      #{it.label}  #{it.note}  #{it.meta}" }
      lines << "      #{evidence.rest} more" if evidence.more?
      # Not twice: a rule whose lever could not fire already says this as its
      # body (SPEC §8.4.2).
      if evidence.counterweight.present? && evidence.counterweight != candidate.body
        lines << "    #{evidence.counterweight}"
      end
      lines
    end

    # ---- what I'm trying (§8.4.3) -----------------------------------------

    def experiments
      rows = Experiment.kept.running.order(:started_on, :id)
                       .map { ExperimentRow.new(it) }
      history = Experiment.history.order(decided_on: :desc, id: :desc).count
      return "\n#{section("What I'm trying")}\n  (nothing running)\n" if rows.empty?

      [ "", section("What I'm trying"),
        *rows.flat_map { [ "", "  [#{it.badge.upcase}] #{it.text}", "    #{it.line}" ] },
        "", "  #{history} in the history" ].join("\n")
    end

    def section(label) = "#{label}\n#{'-' * label.length}"

    # ---- the same context the controller builds ---------------------------

    def context
      @context ||= Insights::Context.new(
        window: window, dates: window.to_a, stats: stats, low: user.low_mgdl,
        high: user.high_mgdl, units: user.units, zones: Zones::Timeline.for(user),
        previous: Glucose::Aggregate.for_window(window.previous, stats: previous_stats),
        previous_stats: previous_stats)
    end

    def stats = @stats ||= DayStat.between(window.start_date, window.end_date).to_a

    def previous_stats
      @previous_stats ||= begin
        before = window.previous
        DayStat.between(before.start_date, before.end_date).to_a
      end
    end
  end
end
