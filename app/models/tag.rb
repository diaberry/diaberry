class Tag < ApplicationRecord
  DEFAULTS = [ "Sick", "Exercise", "Travel", "Hormones", "Stress", "Alcohol" ].freeze

  has_many :day_tags, dependent: :destroy

  validates :name, presence: true, length: { maximum: 40 }
  validate  :name_is_unused

  before_validation :squish_name
  before_create :place_at_end

  scope :ordered, -> { order(:position, :id) }

  def self.seed_library!
    DEFAULTS.each_with_index do |name, i|
      create_with(position: i + 1).find_or_create_by!(name: name)
    end
  end

  def days_in(window)
    day_tags.where(day: window.dates).count
  end

  private

  def squish_name
    self.name = name.to_s.squish
  end

  def name_is_unused
    return if name.blank?
    clash = Tag.where("LOWER(name) = ?", name.downcase)
    clash = clash.where.not(id: id) if persisted?
    errors.add(:name, "is already in your list") if clash.exists?
  end

  def place_at_end
    self.position = (Tag.maximum(:position) || 0) + 1 if position.to_i.zero?
  end
end
