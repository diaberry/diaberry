# A filed clinic visit. The numbers are frozen when it is kept, so re-opening
# the visit years later shows what was actually brought to the room — and
# nothing on it can be edited afterwards (SPEC §8.5).
class Appointment < ApplicationRecord
  encrypts :questions_text
  encrypts :agreed_text

  validates :visited_on, presence: true

  scope :newest_first, -> { order(visited_on: :desc, id: :desc) }

  # One visit per calendar day: keeping a visit twice in a day amends the
  # record rather than filing a twin (SPEC §8.5).
  scope :filed_on, ->(date) { where(visited_on: date) }

  # Everything about the frozen numbers lives here, including how a record
  # filed before Appointments 2.0 degrades.
  def snapshot = @snapshot ||= Appointments::FrozenSnapshot.new(self, today: Current.today)

  def question_lines = questions_text.to_s.lines.map(&:strip).reject(&:empty?)

  def note_lines = agreed_text.to_s.lines.map(&:strip).reject(&:empty?)
end
