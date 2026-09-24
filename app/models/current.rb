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

  # Which clock the person was on, and when (SPEC §4.4): every moment's day
  # and hour. Read once per request — it is the whole of `zone_periods`, a
  # handful of rows — and dropped whenever one of them is saved.
  attribute :zones

  def self.zones = super || (self.zones = Zones::Timeline.for(user))

  # A timeline read before the user was known is UTC's; it must not outlive
  # the user arriving.
  def user=(value)
    super
    self.zones = nil
  end

  # How a time of day is written (SPEC §4.9). A job has no user and gets
  # 12-hour, which is harmless: none of them writes a time anyone reads.
  def self.clock
    user&.clock.presence || Clock::H12
  end

  # "Today" is the date the running clock has reached (SPEC §4.4) — which
  # on the stretch after a clock went back is not the wall's own date.
  def self.today
    zones.day_of(Time.current)
  end
end
