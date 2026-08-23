# The one and only account. Diaberry is single-account by construction: a
# before_create guard makes a second row impossible (SPEC §3.1).
class User < ApplicationRecord
  DIABETES_TYPES = %w[t1 t2 lada gestational].freeze

  TYPE_LABELS = {
    "t1" => "Type 1", "t2" => "Type 2", "lada" => "LADA",
    "gestational" => "Gestational"
  }.freeze

  has_many :passkeys, dependent: :destroy
  has_many :devices, dependent: :destroy
  has_one  :nightscout_connection, dependent: :destroy
  has_one_attached :avatar

  attribute :date_of_birth, :date

  encrypts :name
  encrypts :date_of_birth

  validates :name, presence: true
  validates :units, inclusion: { in: Glucose::Units::ALL }
  validates :diabetes_type, inclusion: { in: DIABETES_TYPES }, allow_blank: true
  validates :diagnosis_year, numericality: {
    only_integer: true, greater_than: 1900, less_than_or_equal_to: ->(_) { Date.current.year }
  }, allow_nil: true
  validates :low_mgdl, :high_mgdl, presence: true
  validate  :range_is_sane
  validate  :date_of_birth_in_the_past
  validate  :avatar_is_a_reasonable_image

  before_validation :ensure_webauthn_id
  before_create :refuse_a_second_account

  def self.sole_user = first

  def self.none? = !exists?

  def first_name = name.to_s.strip.split(/\s+/).first.presence || "you"

  def age
    return nil if date_of_birth.blank?
    today = Current.today
    today.year - date_of_birth.year - (today.strftime("%m%d") < date_of_birth.strftime("%m%d") ? 1 : 0)
  end

  def type_label = TYPE_LABELS[diabetes_type]

  def mgdl? = Glucose::Units.mgdl?(units)

  def target_range = (low_mgdl..high_mgdl)

  def range_label = Glucose::Units.range_label(low_mgdl, high_mgdl, units: units)

  private

  def ensure_webauthn_id
    self.webauthn_id ||= WebAuthn.generate_user_id
  end

  def refuse_a_second_account
    raise ActiveRecord::RecordNotSaved, "Diaberry holds exactly one account" if User.exists?
  end

  def range_is_sane
    return if low_mgdl.blank? || high_mgdl.blank?
    if high_mgdl - low_mgdl < Glucose::Units.min_gap_mgdl - 0.01
      errors.add(:high_mgdl, "needs to sit at least 1.0 mmol/L above the low end")
    end
    errors.add(:low_mgdl, "is outside the usual range")  unless covers?(Glucose::Units.low_bounds_mgdl, low_mgdl)
    errors.add(:high_mgdl, "is outside the usual range") unless covers?(Glucose::Units.high_bounds_mgdl, high_mgdl)
  end

  def covers?(range, value)
    value >= range.begin - 0.5 && value <= range.end + 0.5
  end

  def date_of_birth_in_the_past
    return if date_of_birth.blank?
    errors.add(:date_of_birth, "is in the future") if date_of_birth > Date.current
  end

  def avatar_is_a_reasonable_image
    return unless avatar.attached?
    errors.add(:avatar, "needs to be an image") unless avatar.content_type.to_s.start_with?("image/")
    errors.add(:avatar, "is larger than 5 MB")  if avatar.byte_size > 5.megabytes
  end
end
