class AddClockToUsers < ActiveRecord::Migration[8.1]
  def change
    # How a time of day is written, "12h" or "24h" (SPEC §3.1, §4.9). The
    # default only catches a row nothing else set: onboarding always writes
    # one, and the synthetic seed stays on 12-hour because that is what every
    # screen printed before the setting existed.
    add_column :users, :clock, :string, null: false, default: "12h"

    add_check_constraint :users, "clock IN ('12h', '24h')", name: "users_clock_is_known"

    # An existing account gets what it would have been offered had it signed
    # up today: 24-hour for a European timezone, 12-hour for anything else.
    # Before this, the charts said "2:02 pm" and the loop light said "14:02";
    # any default moves one of them, so it may as well move them towards the
    # clock the person's phone probably shows.
    #
    # The same rule as `Clock.guess`, written out rather than called: a
    # migration must not depend on app code that can change after it ships.
    # Change one and the other has to change with it. A prefix compared
    # exactly, because SQLite's LIKE ignores case and `start_with?` does not.
    up_only { execute "UPDATE users SET clock = '24h' WHERE substr(timezone, 1, 7) = 'Europe/'" }
  end
end
