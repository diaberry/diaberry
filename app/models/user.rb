# The one and only account. Diaberry is single-account by construction: a
# before_create guard makes a second row impossible (SPEC §3.1).
class User < ApplicationRecord
  DIABETES_TYPES = %w[t1 t2 lada gestational].freeze

  # Where the readings come from: Sidecar reads someone else's Nightscout every
  # six hours, Default is the endpoint the AID uploads to (SPEC §3.1).
  SOURCE_MODES = %w[default sidecar].freeze

  AID_APPS = %w[trio loop androidaps other].freeze

  AID_LABELS = {
    "trio" => "Trio", "loop" => "Loop", "androidaps" => "AndroidAPS",
    "other" => "Other AID System"
  }.freeze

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
  validates :source_mode, inclusion: { in: SOURCE_MODES }
  validates :aid_app, inclusion: { in: AID_APPS }, allow_nil: true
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

  def default_mode? = source_mode == "default"

  def sidecar? = source_mode == "sidecar"

  # The name on a chip or in a list.
  def aid_label = AID_LABELS[aid_app]

  # The name inside a sentence. "Other AID System hasn't sent any readings" is
  # not a sentence, and neither is the empty string we have before the person
  # picks an app, so both become a subject that reads.
  def aid_name = aid_app.in?(%w[trio loop androidaps]) ? AID_LABELS[aid_app] : "Your AID app"

  def mgdl? = Glucose::Units.mgdl?(units)

  # Whether the carbs tile and the COB series are shown (SPEC §4.8).
  #
  # NULL means nobody has said, so the data answers: carbs logged recently and
  # the app counts them. Once the toggle is touched the stored value wins for
  # good — an interface that flips itself back after you told it otherwise is
  # worse than one that guesses wrong.
  def counts_carbs? = count_carbs.nil? ? carbs_in_last_14_days? : count_carbs

  # Whether the user has ever expressed a preference, as against the app
  # deriving one. Nothing in the UI shows this; it decides only the default.
  def carbs_pinned? = !count_carbs.nil?

  CARBS_LOOKBACK_DAYS = 14

  # From `day_stats`, never raw treatments: this is a multi-day question and
  # multi-day questions are answered by the aggregate table (SPEC §11.2).
  def carbs_in_last_14_days?
    DayStat.between(Current.today - (CARBS_LOOKBACK_DAYS - 1), Current.today)
           .sum(:carbs_g)
           .to_f
           .positive?
  end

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
