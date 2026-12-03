class AddOnBoardSyncedAtToNightscoutConnections < ActiveRecord::Migration[8.1]
  # How far the loop's own numbers (devicestatus, SPEC §5.8) have been fetched
  # without a gap (SPEC §5.5). `last_synced_at` cannot say it: the sync counts
  # as a success when readings and treatments arrived, and devicestatus is the
  # one collection whose failure is survivable, so a window it failed to answer
  # used to be left behind for good once `last_synced_at` moved past it.
  #
  # Nullable and not backfilled. nil means "no better than last_synced_at",
  # which is what every connection that exists today is owed: the sync reads
  # `on_board_synced_at || last_synced_at`.
  def change
    add_column :nightscout_connections, :on_board_synced_at, :datetime
  end
end
