# Filed visits. Keeping one freezes the numbers, and nothing on it changes
# afterwards — a clinical record you can quietly rewrite months later is worse
# than one you cannot (SPEC §8.5).
class AppointmentsController < ApplicationController
  before_action :load_window, only: :create
  before_action :load_appointment, only: [ :show, :destroy ]

  # The first sentence of the note is what a run gets called. Cut at 70 with an
  # ellipsis past 72, so a title stays a title.
  PREFILL_CUT = 70
  PREFILL_MAX = 72

  def create
    note = params[:agreed_text].to_s.strip
    # Door three (SPEC §8.5): not a keep at all. It bounces straight back with
    # the form open under the note, which is still in the textarea — the note
    # is 🔒 and must never travel in a URL, so it comes back in the flash.
    return open_experiment(note) if params[:test].present?

    open_questions = Question.ordered.to_a

    # The button is never disabled — CSS cannot undo that attribute, and the
    # three states it does carry are advice, not a gate. This is the
    # backstop for pressing it with nothing to keep.
    if note.blank? && open_questions.empty?
      redirect_to appointment_desk_path, alert: "Write down what they said, or add a question first."
      return
    end

    amended = false

    Appointment.transaction do
      existing = Appointment.filed_on(Current.today).first
      if existing
        amend(existing, note, open_questions)
        amended = true
      else
        file(note, open_questions)
      end
      Question.delete_all
    end

    redirect_to appointment_desk_path, notice: amended ?
      "Added to today's visit." : "Kept. Your questions are cleared for next time."
  end

  def show
  end

  def destroy
    @appointment.destroy!
    redirect_to appointment_desk_path, notice: "That visit is gone."
  end

  private

  # Back with the form open under the note. Landing *on* it is the view's job
  # (`into-view`, §7.3): an anchor here would never arrive, because a fragment
  # is not sent to the server and fetch strips it from the redirect Turbo
  # follows.
  def open_experiment(note)
    flash[:agreed_text] = note
    flash[:experiment_prefill] = first_sentence(note)
    redirect_to appointment_desk_path(back_params.merge(experiment: "new"))
  end

  def first_sentence(note)
    text = note.split(/[.\n]/).first.to_s.strip
    text.length > PREFILL_MAX ? "#{text[0, PREFILL_CUT].strip}…" : text
  end

  def back_params = @window.to_params

  def load_appointment = @appointment = Appointment.find(params[:id])

  def file(note, questions)
    snapshot = Appointments::Snapshot.new(@window, user: Current.user)

    Appointment.create!(
      visited_on: Current.today,
      window_start: snapshot.window_start,
      window_end: snapshot.window_end,
      period_label: snapshot.period_label,
      stats_snapshot: snapshot.data,
      questions_text: questions.map(&:text).join("\n"),
      agreed_text: note
    )
  end

  # Keeping a second visit on the same day adds to the first rather than
  # filing a twin. The frozen numbers and the date stay as they were: the
  # record promises they will not move, and re-freezing after a sync would
  # move them.
  def amend(visit, note, questions)
    visit.update!(
      questions_text: append_lines(visit.questions_text, questions.map(&:text)),
      agreed_text: append_lines(visit.agreed_text, [ note ])
    )
  end

  def append_lines(existing, additions)
    ([ existing.to_s ] + additions).map { it.to_s.strip }.reject(&:blank?).join("\n")
  end
end
