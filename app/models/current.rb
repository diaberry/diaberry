# The single account. `Current.user` is memoized per request; session auth
# still gates access (SPEC §3.1, §6.1).
class Current < ActiveSupport::CurrentAttributes
  attribute :user
  # The Device row this request arrived with — the server's half of the session
  # (SPEC §6.1). Nil on the surfaces that need no session at all.
  attribute :device

  def self.timezone
    user&.timezone.presence || "UTC"
  end

  # "Today" is midnight-to-midnight in the user's own timezone (SPEC §4.4).
  def self.today
    Time.current.in_time_zone(timezone).to_date
  end
end
