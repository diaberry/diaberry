# The appointment to-do list. Patterns adds to it with "Ask about this"; the
# desk is where it is worked through (SPEC §8.5).
class QuestionsController < ApplicationController
  include AppointmentDesk

  before_action :load_window
  before_action :load_question, only: [ :update, :destroy, :move ]

  def create
    @question = Question.add_unless_present(params.expect(question: [ :text ])[:text])
    # Patterns sends `after=appointments`: adding a question there is the first
    # half of a journey that ends on the desk, with the new row flashing so it
    # is obvious what just happened (SPEC §8.4.2, §8.5).
    return redirect_to appointment_desk_path(asked: @question.id) if params[:after] == "appointments"
    respond
  end

  def update
    @question.update(question_params)
    @question.destroy! if @question.text.blank?
    respond
  end

  def destroy
    @question.destroy!
    respond
  end

  def move
    @question.move_up!
    respond
  end

  private

  def load_question = @question = Question.find(params[:id])

  def question_params
    permitted = params.expect(question: [ :text, :done ])
    permitted[:text] = permitted[:text].strip if permitted.key?(:text)
    permitted
  end

  # Turbo replaces just the list, so anything half-typed elsewhere on the desk
  # — the "what did they say" notes, most of all — stays put.
  def respond
    load_desk

    respond_to do |format|
      format.turbo_stream { render "questions/update" }
      format.html { redirect_back fallback_location: appointment_desk_path }
    end
  end
end
