module Patterns
  # The timeline of runs that finished and were read (SPEC §8.4.3). Only the
  # archived ones with an answer: something stopped early has no result to
  # report, which is why it is not here.
  class ExperimentHistory
    # Green, amber, and grey for everything that neither worked nor went the
    # other way. A class rather than a colour: the CSP refuses inline styles.
    TONES = { "working" => "good", "other" => "warn" }.freeze
    DEFAULT_TONE = "quiet".freeze

    Entry = Struct.new(:id, :text, :outcome, :did, :note, :day, :year, :show_year, :tone,
                       :spine, keyword_init: true)

    def self.rows(experiments, today: Current.today)
      new(experiments, today: today).rows
    end

    def initialize(experiments, today: Current.today)
      @experiments = experiments
      @today = today
    end

    def any? = @experiments.any?

    def rows
      @rows ||= @experiments.each_with_index.map do |experiment, index|
        row = ExperimentRow.new(experiment)
        decided = experiment.decided_on || experiment.end_on
        year = decided.year.to_s

        Entry.new(id: experiment.id, text: experiment.text, outcome: row.badge,
                  did: row.line, note: experiment.note.presence,
                  day: I18n.l(decided, format: "%-d %b"), year: year,
                  # The year hangs under the date only when it is not this one.
                  show_year: year != @today.year.to_s,
                  tone: TONES.fetch(experiment.verdict, DEFAULT_TONE),
                  # Each row draws its own segment of the spine, from its dot to
                  # the next one — so the last row does not trail into nothing.
                  spine: index < @experiments.length - 1)
      end
    end
  end
end
