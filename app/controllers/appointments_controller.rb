# Archived visits. Creating one freezes the numbers; after that only the "what
# we agreed" note can change (SPEC §8.5).
class AppointmentsController < ApplicationController
  before_action :load_window, only: :create
  before_action :load_appointment, only: [ :show, :update, :destroy ]

  def create
    agreed = params[:agreed_text].to_s.strip
    open_questions = Question.ordered.to_a

    if agreed.blank? && open_questions.empty?
      redirect_to appointment_desk_path, alert: "Write down what they said, or add a question first."
      return
    end

    snapshot = Appointments::Snapshot.new(@window, user: Current.user)

    Appointment.transaction do
      Appointment.create!(
        visited_on: Current.today,
        period_label: snapshot.period_label,
        stats_snapshot: snapshot.rows,
        questions_text: open_questions.map(&:text).join("\n"),
        agreed_text: agreed
      )
      Question.delete_all
    end

    redirect_to appointment_desk_path, notice: "Filed. Your questions are cleared for next time."
  end

  def show
  end

  # The one thing an archived visit lets you change afterwards.
  def update
    @appointment.update(params.expect(appointment: [ :agreed_text ]))

    respond_to do |format|
      format.turbo_stream { head :no_content }
      format.html { redirect_to appointment_path(@appointment) }
    end
  end

  def destroy
    @appointment.destroy!
    redirect_to appointment_desk_path, notice: "That visit is gone."
  end

  private

  def load_appointment = @appointment = Appointment.find(params[:id])
end
