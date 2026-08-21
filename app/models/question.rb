class Question < ApplicationRecord
  encrypts :text

  validates :text, presence: true

  scope :ordered, -> { order(:position, :id) }
  scope :open,    -> { where(done: false) }

  before_create :place_at_end

  # Insights offer "Ask about this"; asking twice must not duplicate a row.
  def self.add_unless_present(text)
    text = text.to_s.strip
    return nil if text.blank?
    return nil if all.any? { it.text == text }
    create!(text: text)
  end

  def move_up!
    previous = Question.ordered.where(position: ...position).last
    return if previous.nil?
    Question.transaction do
      previous_position = previous.position
      previous.update!(position: position)
      update!(position: previous_position)
    end
  end

  private

  def place_at_end
    self.position = (Question.maximum(:position) || 0) + 1 if position.to_i.zero?
  end
end
