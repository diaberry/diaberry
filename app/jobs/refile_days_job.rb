# Files a long stretch of days again after the time zone timeline changed
# (SPEC §3.23): a move dated long ago, or anything past 92 days. Shorter
# changes are re-filed inline by the save itself. While this runs, Profile
# says "Re-sorting your days".
class RefileDaysJob < ApplicationJob
  queue_as :low

  def perform(from, to)
    user = User.sole_user
    return if user.nil?

    Zones::Refile.new(Time.iso8601(from), Time.iso8601(to), user: user).run
  ensure
    Zones::Change.refiled!
  end
end
