# The single account. `Current.user` is memoized per request; session auth
# still gates access (SPEC §3.1, §6.1).
class Current < ActiveSupport::CurrentAttributes
  attribute :user

  def self.timezone
    user&.timezone.presence || "UTC"
  end

  # "Today" is midnight-to-midnight in the user's own timezone (SPEC §4.4).
  def self.today
    Time.current.in_time_zone(timezone).to_date
  end
end
