# The one and only account. Diaberry is single-account by construction: a
# before_create guard makes a second row impossible (SPEC §3.1).
class User < ApplicationRecord
  # Where the readings come from: Sidecar polls someone else's Nightscout every
  # five minutes, Default is the endpoint the AID uploads to (SPEC §3.1).
  SOURCE_MODES = %w[default sidecar].freeze

  AID_APPS = %w[trio loop androidaps].freeze

  AID_LABELS = {
    "trio" => "Trio", "loop" => "Loop", "androidaps" => "AndroidAPS"
  }.freeze

  has_many :passkeys, dependent: :destroy
  has_many :devices, dependent: :destroy
  has_one  :nightscout_connection, dependent: :destroy
  has_one_attached :avatar

  attribute :date_of_birth, :date
  attribute :diagnosed_on, :date

  encrypts :name
  encrypts :date_of_birth
  # When this started. The one fact about the diagnosis a clinician reads, and
  # the one the type never was (SPEC §3.1).
  encrypts :diagnosed_on

  validates :name, presence: true
  validates :units, inclusion: { in: Glucose::Units::ALL }
  validates :clock, inclusion: { in: Clock::ALL }
  validates :source_mode, inclusion: { in: SOURCE_MODES }
  validates :aid_app, inclusion: { in: AID_APPS }, allow_nil: true
  validates :low_mgdl, :high_mgdl, presence: true
  validate  :range_is_sane
  validate  :date_of_birth_in_the_past
  validate  :diagnosed_on_in_the_past
  validate  :avatar_is_a_reasonable_image

  before_validation :ensure_webauthn_id
  before_create :refuse_a_second_account
  # `timezone` is the current home, and `zone_periods` holds the chain of
  # homes it heads (SPEC §3.1, §3.23): whatever writes one writes the other.
  # On create too: the column defaults to "UTC", so an account made in UTC
  # has no change to see and would get no first home.
  after_save :follow_home, if: -> { timezone.present? && (saved_change_to_timezone? || previously_new_record?) }

  def self.sole_user = first

  def self.none? = !exists?

  # What a year-only diagnosis becomes. January because it is the only part of
  # the year the number told us; a made-up month would read as knowledge.
  def self.diagnosed_on_from_year(year)
    return nil if year.blank? || year.to_i <= 0
    Date.new(year.to_i, 1, 1)
  end

  def first_name = name.to_s.strip.split(/\s+/).first.presence || "you"

  def age
    return nil if date_of_birth.blank?
    today = Current.today
    today.year - date_of_birth.year - (today.strftime("%m%d") < date_of_birth.strftime("%m%d") ? 1 : 0)
  end

  def diagnosed_label
    return nil if diagnosed_on.blank?
    "diagnosed #{I18n.l(diagnosed_on, format: '%-d %b %Y')}"
  end

  def default_mode? = source_mode == "default"

  def sidecar? = source_mode == "sidecar"

  # The name on a chip or in a list.
  def aid_label = AID_LABELS[aid_app]

  # The name inside a sentence. Before the person picks an app — and for the
  # whole of Sidecar mode, where we never learn what is behind the Nightscout —
  # there is no name, so it becomes a subject that reads.
  def aid_name = AID_LABELS[aid_app] || "Your AID app"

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

  def follow_home
    ZonePeriod.follow_home!(timezone)
    Current.zones = nil
  end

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

  def diagnosed_on_in_the_past
    return if diagnosed_on.blank?
    errors.add(:diagnosed_on, "is in the future") if diagnosed_on > Date.current
  end

  def avatar_is_a_reasonable_image
    return unless avatar.attached?
    errors.add(:avatar, "needs to be an image") unless avatar.content_type.to_s.start_with?("image/")
    return if avatar.byte_size <= Avatar::MAX_UPLOAD_BYTES

    errors.add(:avatar, "is larger than #{Avatar::MAX_UPLOAD_BYTES / 1.megabyte} MB")
  end
end
