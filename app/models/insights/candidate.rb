module Insights
  # One thing worth saying, in the app's own voice: a claim, a quiet detail,
  # and — where there is something to ask a clinic — the question already
  # written in the first person (SPEC §9).
  #
  # `subject` is what an Ignore applies to when a rule can fire about more than
  # one thing (an afternoon, a Friday); `window` is the part of the day an
  # experiment started from this pattern watches. `explains` marks a row that can
  # say what is behind the lows or the highs, and so goes ahead of one that only
  # counts them: for lows, what came before at least half of the low days
  # (`Rules::Base#explains_lows?`). `joins` is the window of the highs row this one
  # belongs under, and `cause` is a body without its fallback (`joined_by`).
  Candidate = Struct.new(:rule, :rank, :tone, :title, :body_source, :ask, :group,
                         :subject, :window, :lane, :explains, :evidence_source,
                         :joins, :cause_source, keyword_init: true) do
    def ask? = ask.present?

    # The body is built when something asks for it, for the same reason the
    # evidence is: every rule runs and three survive, and a body can be
    # the most expensive thing a rule does. When a logged lever's gate fails
    # the body asks what the loop had on board, which is a bounded read of the
    # period's samples — worth paying for the three rows somebody will read,
    # not for the twelve nobody will (SPEC §8.4.2, §9).
    def body
      return @body if defined?(@body)
      @body = body_source.respond_to?(:call) ? body_source.call : body_source
    end

    # This row with another's claim under it: whatever this one could say about
    # why, then the other's title. The two sit side by side and neither is called
    # the reason for the other. The fallback goes, because it only counts the days
    # the title left out, and the grey line under the rows says that too. The
    # other's own grey line holds its numbers, and goes under the rows as well.
    def joined_by(other)
      self.class.new(**to_h, ask: [ ask, other.ask ].compact_blank.join(" "),
                     body_source: -> { [ cause_source&.call, other.title ].compact.join(" ") },
                     evidence_source: -> { evidence_with(other) })
    end

    def evidence_with(other)
      return if evidence.nil?
      lines = [ evidence.counterweight, other.evidence&.counterweight ]
      Evidence.new(**evidence.to_h, counterweight: lines.compact.join(" ").presence)
    end

    # Evidence costs a pass over the period's readings, so it is built when
    # something asks for it. Every rule runs; three survive the engine,
    # and only those three are ever asked (SPEC §8.4.2).
    def evidence
      return @evidence if defined?(@evidence)
      @evidence = evidence_source&.call
    end

    def sources? = evidence&.any? || false
  end
end
