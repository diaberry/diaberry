class CreateZonePeriods < ActiveRecord::Migration[8.1]
  # Written out rather than the app's ZonePeriod: a migration must not depend
  # on app code that can change after it ships. The columns it encrypts are
  # the same two.
  class Row < ActiveRecord::Base
    self.table_name = "zone_periods"
    encrypts :city, :zone
  end

  # Which clock the person was on, and when (SPEC §3.23, §4.4): the homes
  # they have lived in, as a chain, and the trips laid over them. Health data
  # like everything else here — where someone was is who they are — so the
  # place is encrypted, and the table is always loaded whole rather than
  # queried by it.
  def up
    create_table :zone_periods do |t|
      t.string :kind, null: false
      t.string :city, null: false
      t.string :zone, null: false
      t.datetime :starts_at
      t.integer :start_minute
      t.datetime :ends_at
      t.integer :end_minute
      t.timestamps
    end
    add_check_constraint :zone_periods, "kind IN ('home', 'trip')", name: "zone_periods_kind_is_known"

    # The one home an existing account has always had. With this row alone
    # the timeline answers exactly what `users.timezone` answered, so no day
    # moves (SPEC §4.4).
    Row.reset_column_information
    zone = select_value("SELECT timezone FROM users LIMIT 1").presence
    return if zone.nil?

    Row.create!(kind: "home", zone: zone, city: zone.split("/").last.tr("_", " "))
  end

  def down
    drop_table :zone_periods
  end
end
