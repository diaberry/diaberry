class DayTag < ApplicationRecord
  belongs_to :tag

  validates :day, presence: true
  validates :tag_id, uniqueness: { scope: :day }

  scope :between, ->(from, to) { where(day: from..to) }

  # { Date => ["Sick", "Travel"] } for a window, in one query.
  def self.names_by_day(dates)
    joins(:tag).where(day: dates).order("tags.position").pluck(:day, "tags.name")
        .each_with_object({}) { |(day, name), out| (out[day] ||= []) << name }
  end
end
