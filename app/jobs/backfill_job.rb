class BackfillJob < ApplicationJob
  queue_as :backfill

  # One at a time: a second backfill would only fight the first for the same
  # rows, and both would hammer the same Nightscout instance.
  limits_concurrency to: 1, key: -> { "nightscout-backfill" }

  discard_on ActiveJob::DeserializationError

  def perform
    connection = User.sole_user&.nightscout_connection
    return if connection.nil?

    Nightscout::Backfill.new(connection).run
  end
end
