# Takes a staged .berry into the account (SPEC §8.12.5). One at a time, and long
# enough to outlast a real restore: five years is minutes, and when the
# duration runs out Solid Queue takes the holder for dead and lets the next in.
#
# The staged file is purged only when the restore has finished. A restore that
# stops leaves it where it is, with its reason in `Berry::Restore.progress`, so
# that the same job can be run again and finish (B13, T15): what is written is
# either replaced or skipped where it is already there.
#
# It does not raise. `Berry::Restore` already told the progress what went
# wrong, in words for a person, and a job that raised would have that message
# retried three times and then kept in the failed-execution table with its
# backtrace for a month. An error never carries a value, but a retry of
# something the person must decide on (try again, or go in without history)
# is not the queue's to make.
class BerryRestoreJob < ApplicationJob
  queue_as :backfill

  limits_concurrency to: 1, key: "berry", duration: 2.hours

  def perform(blob)
    user = User.sole_user
    return if user.nil? # erased since it was asked for

    result = blob.open { |file| Berry::Restore.new(file, user: user).run }
    blob.purge if result
  rescue Berry::Refused, Berry::Restore::Failed
    nil
  rescue ActiveStorage::FileNotFoundError
    Berry::Restore.fail!(Berry::Refused.new(:damaged))
  end
end
