require "test_helper"

class QuestionTest < ActiveSupport::TestCase
  test "question text is encrypted at rest" do
    question = Question.create!(text: "Why do I run high after dinner?")

    raw = Question.connection.select_value("SELECT text FROM questions WHERE id = #{question.id}")

    assert_no_match(/dinner/, raw.to_s)
    assert_equal "Why do I run high after dinner?", question.reload.text
  end

  test "asking about the same insight twice adds one question" do
    text = "My glucose runs high in the afternoon. What should I change?"

    assert_difference "Question.count", 1 do
      Question.add_unless_present(text)
      Question.add_unless_present(text)
    end
  end

  test "blank text is never added" do
    assert_no_difference "Question.count" do
      Question.add_unless_present("   ")
      Question.add_unless_present(nil)
    end
  end

  test "questions land at the end and can be moved up" do
    first = Question.create!(text: "One")
    second = Question.create!(text: "Two")

    assert_equal [ first, second ], Question.ordered.to_a

    second.move_up!

    assert_equal [ second, first ], Question.ordered.to_a
  end

  test "moving the first question up does nothing" do
    first = Question.create!(text: "One")
    Question.create!(text: "Two")

    first.move_up!

    assert_equal "One", Question.ordered.first.text
  end
end
