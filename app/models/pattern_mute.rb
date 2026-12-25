# One pattern the person has decided about (SPEC §3.22, §8.4.2). Ignoring is
# not deleting: the rule keeps running, and if the thing is still true in three
# months it says so again. Someone who ignores it twice has answered the
# question, and the second ignore lasts a year.
class PatternMute < ApplicationRecord
  scope :active, -> { where(muted_until: Current.today..) }

  # Idempotent. A pattern already ignored and still inside its season is left
  # alone rather than having its clock restarted — pressing Ignore on a row
  # that is already gone should not be able to extend anything.
  def self.ignore!(rule, subject = "")
    mute = find_or_initialize_by(rule: rule.to_s, subject: subject.to_s)

    if mute.new_record?
      mute.update!(muted_until: Current.today + Insights::Thresholds::MUTE_DAYS)
    elsif mute.muted_until < Current.today
      mute.update!(muted_until: Current.today + Insights::Thresholds::MUTE_AGAIN_DAYS)
    end

    mute
  end

  # `{ settled:, today: }`, each a list of `[rule, subject]`, for the engine:
  # an ignore pressed today only empties its spot, and from tomorrow the next
  # one gets its turn (SPEC §3.22). One query. `updated_at`, because a second
  # ignore writes the same row again; one pressed on a live ignore writes
  # nothing, so its day does not move.
  def self.standing
    today, settled = active.pluck(:rule, :subject, :updated_at)
                           .partition { |*, at| Current.zones.day_of(at) == Current.today }
    { settled: settled.map { it.first(2) }, today: today.map { it.first(2) } }
  end

  def active? = muted_until >= Current.today
end
