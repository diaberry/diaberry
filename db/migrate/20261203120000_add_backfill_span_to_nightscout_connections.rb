class AddBackfillSpanToNightscoutConnections < ActiveRecord::Migration[8.1]
  # How far an interrupted history import got (SPEC §3.3, §5.4): the stretch of
  # history it has already brought across, as { newer, older, saved_at }, all
  # ISO 8601 instants. The import walks backwards from now, so "everything
  # between older and newer is in" is what a later run needs to carry on rather
  # than start from today again.
  #
  # Two edges, not one, because the instance goes on receiving readings after
  # the walk began, and the live sync reaches back only a couple of days: a run
  # that jumped straight to `older` would leave a hole between the two when it
  # resumes days later.
  #
  # Nullable and not backfilled: nil means no walk is waiting to be continued,
  # which is what every connection that exists today is owed. Cleared when the
  # walk finishes and when the address or the secret changes.
  def change
    add_column :nightscout_connections, :backfill_span, :json
  end
end
