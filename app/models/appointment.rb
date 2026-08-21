# An archived clinic visit. The numbers are frozen at archive time so that
# re-opening the visit years later shows what was actually discussed.
class Appointment < ApplicationRecord
  encrypts :questions_text
  encrypts :agreed_text

  validates :visited_on, presence: true

  scope :newest_first, -> { order(visited_on: :desc, id: :desc) }

  def stats = Array(stats_snapshot).map { |row| { label: row["label"], value: row["value"] } }

  def question_lines = questions_text.to_s.lines.map(&:strip).reject(&:empty?)

  def tir_stat = stats.find { it[:label] == "Time in range" }&.fetch(:value)
end
