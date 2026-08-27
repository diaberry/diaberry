class AddSnapshotWindowToAppointments < ActiveRecord::Migration[8.0]
  # The pill on a filed visit used to read "Last 2 weeks" — a label relative to
  # today, printed on a record about the past, and therefore false on anything
  # older than the window it names. Store the real first and last day instead
  # (SPEC §8.5).
  #
  # `period_label` stays: records filed before this migration have no dates to
  # fall back on, and their span label is the only honest thing they hold
  # (SPEC §3.10).
  def change
    add_column :appointments, :window_start, :date
    add_column :appointments, :window_end, :date
  end
end
