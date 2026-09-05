module Patterns
  # The create card, and the edit card, which are the same card (SPEC §8.4.3).
  # Same field order, same chips, same buttons — an edit that looked different
  # from a create would read as a different thing.
  class ExperimentForm
    DEFAULT_WINDOW = "all".freeze
    DEFAULT_DAYS = 14

    Chip = Struct.new(:value, :label, :selected, keyword_init: true)

    attr_reader :experiment, :window, :days, :source, :pattern_rule, :back

    # `window`, `days`, `text` and `note` are whatever the door that opened the
    # form knew; an edit passes the experiment and takes its values instead.
    # `rule` is the pattern a run was started from, which the row keeps so the
    # two can be read together later.
    def initialize(experiment: nil, window: nil, days: nil, text: nil, note: nil,
                   source: nil, rule: nil, back: nil, running_count: 0)
      @experiment = experiment
      @window = pick_window(experiment&.window || window)
      @days = pick_days(experiment&.days || days)
      @text = experiment&.text || text
      @note = experiment&.note || note
      @pattern_rule = rule.presence
      @source = pick_source(experiment&.source || source || (@pattern_rule && "pattern"))
      # Where to land after saving. Patterns is the default and says nothing;
      # the other two doors name themselves so the person stays where they were.
      @back = back.presence
      @running_count = running_count
    end

    def editing? = experiment.present?

    def text = @text.to_s
    def note = @note.to_s

    def label = t(editing? ? "edit_label" : "new_label")
    def submit = t(editing? ? "save_change" : "start_watching")

    def windows
      Experiment::WINDOWS.map do |key, meta|
        Chip.new(value: key, label: meta[:chip], selected: key == window)
      end
    end

    def lengths
      Experiment::LENGTHS.map do |value, meta|
        Chip.new(value: value, label: meta[:chip], selected: value == days)
      end
    end

    # What the app promises in return: it will say nothing at all until the run
    # is over.
    def promise = t("promise", end: I18n.l(end_on, format: "%-d %B"))

    def end_on = (experiment&.started_on || Current.today) + days

    # A soft limit, and deliberately so: it warns and still saves. Three
    # overlapping changes make every verdict harder to trust, but whose changes
    # they are has already been settled.
    def over_limit? = !editing? && @running_count >= Insights::Thresholds::RUNNING_SOFT_LIMIT

    # The library the placeholder cycles through, in the design's order. Nobody
    # should have to stare at an empty box wondering what counts as one.
    def ideas = t("ideas")

    private

    def pick_window(value) = Experiment::WINDOWS.key?(value.to_s) ? value.to_s : DEFAULT_WINDOW

    def pick_days(value) = Experiment::LENGTHS.key?(value.to_i) ? value.to_i : DEFAULT_DAYS

    def pick_source(value) = Experiment::SOURCES.include?(value.to_s) ? value.to_s : "manual"

    def t(key, **vars) = I18n.t("patterns.experiments.#{key}", **vars)
  end
end
