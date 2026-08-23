class Passkey < ApplicationRecord
  belongs_to :user
  # The sessions this credential opened. Removing it ends them (SPEC §6.1) —
  # the database does that half, PasskeysController spares the device doing the
  # removing.
  has_many :devices, dependent: :destroy

  validates :external_id, presence: true, uniqueness: true
  validates :public_key, presence: true

  scope :recent, -> { order(Arel.sql("last_used_at DESC NULLS LAST, created_at DESC")) }

  def display_nickname = nickname.presence || "Passkey"

  # "Mac", "iPhone" — a plain-words guess from the user agent, editable
  # afterwards (SPEC §6.1). The same guess names a device row, so it lives in
  # one place.
  def self.nickname_from(user_agent) = DeviceName.device(user_agent)
end
