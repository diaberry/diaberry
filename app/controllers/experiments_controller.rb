# Starting, editing and stopping a run (SPEC §8.4.3). Three doors lead here —
# a pattern, a Therapy change and an appointment note — so every action
# redirects back to wherever it was pressed rather than assuming Patterns.
class ExperimentsController < ApplicationController
  include WindowParams

  before_action :load_window
  before_action :load_experiment, only: [ :update, :stop, :archive, :extend_run, :destroy ]

  def create
    experiment = Experiment.new(experiment_params.merge(started_on: Current.today))

    if experiment.save
      flash[:experiment_started] = { "text" => started_line(experiment), "see_it" => off_patterns? }
      keep_the_note
      redirect_to back_to(anchor: "experiments")
    else
      # Nothing to say that the form does not already show: an empty field is
      # the only way to fail, and the field is still there. Back to the door it
      # came in by, though — a failed save on the appointment desk used to land
      # on Patterns.
      keep_the_note
      redirect_to back_to(experiment: "new")
    end
  end

  # Changed your mind. The card goes and the note stays: it comes back in the
  # body of this request because a link could not carry it (SPEC §8.5).
  def cancel
    keep_the_note
    redirect_to back_to
  end

  def update
    @experiment.update(experiment_params.except(:source, :pattern_rule))
    # Back to the open row, not the collapsed section: saving an edit must not
    # take the thing you were reading away.
    redirect_to back_to(experiment: @experiment.id)
  end

  def stop
    @experiment.update!(state: "closed", outcome: "stopped")
    redirect_to back_to
  end

  # The answer has been read: the row moves to the history.
  def archive
    @experiment.update!(state: "closed", outcome: "archived")
    redirect_to back_to
  end

  # The same change, watched for the next length up. `started_on` does not
  # move, so the row reads "Day 15 of 30" at once and the stretch it is
  # compared against grows into the past by the same amount (SPEC §8.4.3).
  def extend_run
    length = @experiment.next_length
    return redirect_to back_to if length.nil?

    @experiment.update!(days: length, state: "running", outcome: nil,
                        verdict: nil, verdict_data: nil, decided_on: nil)
    redirect_to back_to(experiment: @experiment.id)
  end

  # Never destroyed: a closed run is still a change that happened, and the next
  # experiment's collision check has to be able to see it (SPEC §3.21).
  def destroy
    @experiment.update!(deleted_at: Time.current)
    redirect_to back_to(history: 1)
  end

  private

  def load_experiment = @experiment = Experiment.kept.find(params[:id])

  def experiment_params
    params.expect(experiment: [ :text, :note, :window, :days, :source, :pattern_rule ])
          .tap { it[:source] = "manual" unless Experiment::SOURCES.include?(it[:source]) }
  end

  # The doors name themselves so the person lands back where they pressed.
  def back_to(**extra)
    case params[:back]
    when "therapy" then therapy_path(back_params)
    when "appointment_desk" then appointment_desk_path(back_params)
    else patterns_path(**back_params, **extra)
    end
  end

  def off_patterns? = %w[therapy appointment_desk].include?(params[:back])

  # What was written in "What they told me" survives making an experiment out
  # of it. The card is opened from that note, and every way out of the card —
  # saving, failing, cancelling — used to come back to an empty box (user report:
  # "can we dont cut anything from what did they change EVEN if we create
  # experiment out of it?"). The flash, not the query string: it is 🔒.
  def keep_the_note
    note = params[:agreed_text]
    flash[:agreed_text] = note if note.present?
  end

  # The period is not in here: `load_window` read it from the same form, and
  # `default_url_options` puts it on every path this controller builds. Adding
  # it again would put `length` in the query twice, under two spellings.
  def back_params
    params.permit(:mode, hide: [], dows: []).to_h.compact_blank.symbolize_keys
  end

  def started_line(experiment)
    I18n.t("patterns.experiments.started", end: I18n.l(experiment.end_on, format: "%-d %B"))
  end
end
