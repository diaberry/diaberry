module Patterns
  # One row in "What I'm trying" (SPEC §8.4.3). While a run is going the row
  # shows progress and nothing else — no half-time verdict, because a
  # three-day trend is noise and showing one would invite people to give up on
  # a change before it could have worked.
  class ExperimentRow
    attr_reader :experiment

    delegate :id, :text, :note, :days, :window, :verdict, :progress, :ring_offset,
             :started_on, :end_on, to: :experiment

    def initialize(experiment, open: false, editing: false)
      @experiment = experiment
      @open = open
      @editing = editing
    end

    def open? = @open || editing?
    def editing? = @editing
    def running? = verdict.nil?

    def badge = t("badges.#{running? ? 'running' : verdict}")

    # The atom in its progress ring while it runs; the verdict marks arrive
    # with the verdicts.
    def mark = running? ? "running" : verdict

    def line = running? ? running_meta : ""

    def note_line = note.presence && t("why", note: note)

    # Symbols, not paths: which routes these are is the view's business.
    def action_keys = running? ? %i[edit stop] : []

    private

    def running_meta
      t("running_meta", n: progress, days: days,
                        your: Experiment::WINDOWS.fetch(window)[:your],
                        end: I18n.l(end_on, format: "%-d %B"))
    end

    def t(key, **vars) = I18n.t("patterns.experiments.#{key}", **vars)
  end
end
