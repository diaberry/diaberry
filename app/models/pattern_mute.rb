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

  # `{ [rule, subject] => date }` for the engine to check against, so thirteen
  # rules cost one query.
  def self.active_keys
    active.pluck(:rule, :subject, :muted_until)
          .to_h { |rule, subject, until_date| [ [ rule, subject ], until_date ] }
  end

  def active? = muted_until >= Current.today
end
