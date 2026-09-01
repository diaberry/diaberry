class AddBackoffToNightscoutConnections < ActiveRecord::Migration[8.1]
  def change
    # At a five-minute cadence a Nightscout that has gone away is asked 288
    # times a day for nothing. These two are what lets the poll slow down after
    # a few refusals and snap back on the first answer (SPEC §5.5).
    #
    # `last_checked_at` is deliberately not `last_synced_at`: that one is
    # success-only, and the status line reads it as "last synced". An attempt
    # that failed is not a sync, but it is what the backoff counts from.
    # Neither is health data, so neither is encrypted (SPEC §3.3).
    add_column :nightscout_connections, :consecutive_failures, :integer, null: false, default: 0
    add_column :nightscout_connections, :last_checked_at, :datetime
  end
end
