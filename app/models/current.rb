# The single account. `Current.user` is memoized per request; session auth
# still gates access (SPEC §3.1, §6.1).
class Current < ActiveSupport::CurrentAttributes
  attribute :user
  # The Device row this request arrived with — the server's half of the session
  # (SPEC §6.1). Nil on the surfaces that need no session at all.
  attribute :device

  # How fresh the loop's own numbers are (SPEC §7.2). Computed on read, so it
  # is memoised for the length of the request rather than worked out again for
  # the header, the chip, the greying and every etag that carries them.
  attribute :loop_light

  def self.loop_light = super || (self.loop_light = Beacon::LoopLight.current)

  # The first and last day there is anything for. Same reason as above: the
  # period control asks on every windowed screen, the diary's empty panel asks
  # again, and it is two min/max that should happen once.
  attribute :history

  def self.history = super || (self.history = History.current)

  def self.timezone
    user&.timezone.presence || "UTC"
  end

  # How a time of day is written (SPEC §4.9). Every screen reads 12-hour until
  # the account can choose; the loop light, the updater line and the Therapy
  # history still ask `Clock` for 24-hour by name, as they always printed it.
  def self.clock
    Clock::H12
  end

  # "Today" is midnight-to-midnight in the user's own timezone (SPEC §4.4).
  def self.today
    Time.current.in_time_zone(timezone).to_date
  end
end
