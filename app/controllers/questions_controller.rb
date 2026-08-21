# The appointment to-do list. Patterns adds to it with "Ask about this"; the
# rest of it arrives with the appointment desk (PLAN §8.5).
class QuestionsController < ApplicationController
  def create
    text = params.expect(question: [ :text ])[:text]
    Question.add_unless_present(text)

    redirect_back fallback_location: patterns_path, notice: "Added to my questions."
  end

  def update
    question = Question.find(params[:id])
    question.update(params.expect(question: [ :text, :done ]))
    redirect_back fallback_location: appointment_desk_path
  end

  def destroy
    Question.find(params[:id]).destroy!
    redirect_back fallback_location: appointment_desk_path
  end

  def move
    Question.find(params[:id]).move_up!
    redirect_back fallback_location: appointment_desk_path
  end
end
