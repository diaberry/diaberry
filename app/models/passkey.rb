class Passkey < ApplicationRecord
  belongs_to :user

  validates :external_id, presence: true, uniqueness: true
  validates :public_key, presence: true

  scope :recent, -> { order(Arel.sql("last_used_at DESC NULLS LAST, created_at DESC")) }

  def display_nickname = nickname.presence || "Passkey"

  # "MacBook", "iPhone" — a plain-words guess from the user agent, editable
  # afterwards (PLAN §6.1).
  def self.nickname_from(user_agent)
    ua = user_agent.to_s
    case ua
    when /iPhone/            then "iPhone"
    when /iPad/              then "iPad"
    when /Android/           then "Android phone"
    when /Macintosh|Mac OS X/ then "Mac"
    when /Windows/           then "Windows PC"
    when /Linux/             then "Linux PC"
    else "This device"
    end
  end
end
