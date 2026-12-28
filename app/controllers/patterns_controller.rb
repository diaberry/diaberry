class PatternsController < ApplicationController
  # Above the filters, so that what they build is put away as well.
  include ReleasesWorkingData

  before_action :load_window
  before_action :load_period

  HOUR_FRAME = "hour-by-hour".freeze

  # Reads the window's raw readings once (≤ 92 days, index-served by `day`) plus
  # its day_stats. Everything except "What your tags explain" is computed over
  # the filtered set of days (SPEC §8.4).
  def show
    return render_hour_by_hour if turbo_frame_request_id == HOUR_FRAME

    # Coming back from a day, Time machine opens where it was left (SPEC §8.3).
    @way_back = TimeMachine::WayBack.from(params)
    @library = Tag.ordered.to_a
    @hidden_tags = hidden_tags
    @hidden_days = days_hidden_by_tags

    # This is the one routine screen that scans raw readings, and the browser
    # revalidates on every visit (never_store_health_data) — so an ETag turns
    # each unchanged revisit into a 304 instead of a 26k-row scan (SPEC §11.6).
    # Questions are in the key because "Ask about this" flips to "Added".
    # The period before is in the key as well as the period itself: the card
    # and the rail's delta chips both render it, and a row that moved there
    # would otherwise come back as a 304 with the version before it (SPEC §11.6).
    return unless stale?(etag: [ @window.to_params,
                                 cache_stamp(unfiltered_stats.filter_map(&:updated_at).max),
                                 cache_stamp(previous_stats.filter_map(&:updated_at).max),
                                 cache_stamp(DayTag.maximum(:updated_at)),
                                 cache_stamp(Question.maximum(:updated_at)),
                                 cache_stamp(PatternMute.maximum(:updated_at)),
                                 cache_stamp(Current.user.updated_at), Current.user.counts_carbs?,
                                 @hidden_tags, selected_weekdays,
                                 params[:mode].to_s, @period.open?, @way_back&.to_params,
                                 params[:open].to_s, params[:all].present?, params[:more].present?,
                                 params[:experiment].to_s, params[:edit].to_s,
                                 params[:history].present?, params[:remove].to_s,
                                 cache_stamp(Experiment.kept.maximum(:updated_at)),
                                 # The card's notes line names the Therapy changes inside the
                                 # period. A change does not touch the user, and deleting an old
                                 # one leaves the newest `updated_at` where it was, so the count
                                 # is in the key too.
                                 cache_stamp(Therapy::Change.maximum(:updated_at)),
                                 Therapy::Change.count,
                                 install_banner_state, tour_state, Current.loop_light.etag,
                                 Experiment.unseen.count,
                                 # An ignore's spot fills again when the day turns.
                                 seen_on, Current.today ],
                          public: false)

    @dates = @window.to_a - @hidden_days
    @stats = unfiltered_stats.reject { @hidden_days.include?(it.day) }

    @context = build_context
    engine = Insights::Engine.new(@context, **PatternMute.standing)
    @insights = engine.shown
    @more_insights = engine.rest
    # A link to a row behind "See more" opens what it is behind.
    @more_open = @more_insights.any? && (params[:more].present? || @more_insights.any? { it.rule == params[:open] })
    @tldr = Insights::Tldr.new(@context)
    @asked = Question.pluck(:text)

    @experiment_rows = experiment_rows
    @experiment_form = experiment_form
    @spare_experiment_form = spare_experiment_form
    @experiment_history = Patterns::ExperimentHistory.new(
      Experiment.history.order(decided_on: :desc, id: :desc).to_a)

    # Reading the tab is what marks the answers read. `update_all`, because
    # nothing about this is worth a callback or a bumped `updated_at`.
    Experiment.unseen.update_all(seen_at: Time.current)
    mark_patterns_seen

    @day_parts = Patterns::DayParts.new(@context.readings, low: low, high: high).parts
    @week_bars = Patterns::WeekBars.new(@stats).bars
    @tag_rows = Patterns::TagExplanations.new(@window, stats: unfiltered_stats,
                                              hidden_tags: @hidden_tags).rows

    @chart = Charts::HourByHour.new(weekday_slots, low: low, high: high,
                                    units: units, mode: params[:mode].to_s)
    @weekdays = selected_weekdays

    @rail = Rail.new(@context.aggregate, units: units, low: low, high: high,
                     previous: previous_aggregate)
  end

  private

  # A weekday chip or a mode pill changes one section, and Turbo asks for that
  # section by name — so answer with it and nothing else. The whole page for
  # one chip meant twenty rules, the tag explanations and the experiments
  # all ran to redraw a chart that takes 5 ms to build: 400 ms and 86 KB at
  # ninety days, of which the browser kept 35 and threw the rest away
  # (SPEC §8.4.6, §11.7).
  #
  # No `stale?`: the chart a tap asks for is by definition not the one the
  # browser is already showing, so an ETag here would buy a 304 that never
  # comes and cost the queries to build the key.
  def render_hour_by_hour
    @library = Tag.ordered.to_a
    @hidden_tags = hidden_tags
    @hidden_days = days_hidden_by_tags
    @weekdays = selected_weekdays
    @chart = Charts::HourByHour.new(Glucose::Slots.for(chart_dates), low: low, high: high,
                                    units: units, mode: params[:mode].to_s)

    render partial: "patterns/hour_by_hour", locals: { chart: @chart, weekdays: @weekdays }
  end

  # The same set of days the whole page would have fed the chart: the window,
  # less the days a hidden tag covers, less the weekdays turned off.
  def chart_dates
    dates = @window.to_a - @hidden_days
    return dates if @weekdays.length == 7
    dates.select { @weekdays.include?((it.wday + 6) % 7) }
  end

  # Deviation A (SPEC §8.4.4): the tab is not a daily habit, so with no length
  # in the URL it opens on the stretch since the person last looked, rounded to
  # one of the three the control offers.
  def default_length = Window.nearest_length(days_since_last_look)

  def days_since_last_look
    seen_on && (Current.today - seen_on).to_i
  end

  # The date Patterns was last opened, on the clock that was in force then
  # (SPEC §4.4): a UTC date put a visit just after local midnight on the day
  # before.
  def seen_on
    seen = Current.user.patterns_seen_at
    seen && Current.zones.day_of(seen)
  end

  # Once a day, and with `update_column`: its date is in the ETag key, so
  # writing it on every render would turn the key over on every visit — and
  # `users.updated_at` is in the key too. Once a day is exactly as often as the
  # default period can change (SPEC §11.6).
  def mark_patterns_seen
    return if seen_on == Current.today
    Current.user.update_column(:patterns_seen_at, Time.current)
  end

  def low = Current.user.low_mgdl
  def high = Current.user.high_mgdl
  def units = Current.user.units

  def hidden_tags
    Array(params[:hide]).compact_blank & @library.map(&:name)
  end

  def days_hidden_by_tags
    return [] if @hidden_tags.empty?
    DayTag.joins(:tag).where(day: @window.dates, tags: { name: @hidden_tags }).distinct.pluck(:day)
  end

  # Also the source for @stats — one day_stats query serves both the filtered
  # sections and "What your tags explain".
  def unfiltered_stats
    @unfiltered_stats ||= DayStat.between(@window.start_date, @window.end_date).to_a
  end

  # Mon–Sun chips, at least one always on.
  def selected_weekdays
    given = Array(params[:dows]).compact_blank.map(&:to_i).select { it.between?(0, 6) }
    given.presence || (0..6).to_a
  end

  # Filtered in Ruby from the window's single pass over its readings.
  def weekday_slots
    days = selected_weekdays
    return @context.slots if days.length == 7

    readings = @context.readings.select { days.include?((it[:day].wday + 6) % 7) }
    Glucose::Slots.from_readings(readings)
  end

  # Anything not closed: a run that has finished but has not been archived is
  # still something you are trying, and its answer is what you came for.
  def open_experiments
    @open_experiments ||= Experiment.kept.running.order(:started_on, :id).to_a
  end

  def experiment_rows
    open_experiments.map do |experiment|
      Patterns::ExperimentRow.new(experiment,
                                  open: params[:experiment].to_s == experiment.id.to_s,
                                  editing: params[:edit].to_s == experiment.id.to_s)
    end
  end

  # `?experiment=new` opens the create card, with whatever the door that sent
  # it knew about the window and the length.
  def experiment_form
    return nil unless params[:experiment] == "new"
    Patterns::ExperimentForm.new(window: params[:window], days: params[:days],
                                 rule: params[:rule], running_count: open_experiments.length)
  end

  # The blank card, drawn hidden beside "Try an experiment" so the press opens
  # it on the page (`create_card_controller.js`). Not while another card is
  # open: an edit card is the same form, and two would share their field ids.
  def spare_experiment_form
    return nil if @experiment_form || params[:edit].present?
    Patterns::ExperimentForm.new(running_count: open_experiments.length)
  end

  def build_context
    Insights::Context.new(window: @window, dates: @dates, stats: @stats, low: low, high: high,
                          units: units, previous: previous_aggregate,
                          previous_stats: previous_stats)
  end

  # One query for the period before, serving both the rail's delta chips and
  # the card's own comparison — the aggregate is built from these rows rather
  # than fetching them again (SPEC §11.2).
  def previous_stats
    @previous_stats ||= begin
      previous = @window.previous
      DayStat.between(previous.start_date, previous.end_date).to_a
    end
  end

  def previous_aggregate
    @previous_aggregate ||= Glucose::Aggregate.for_window(@window.previous, stats: previous_stats)
  end
end
