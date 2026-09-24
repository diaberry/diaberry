class RefileMidnightClockChanges < ActiveRecord::Migration[8.1]
  # A date starts the first moment the clock reaches its midnight and never
  # comes back (SPEC §4.4). Where a clock goes back *at* midnight — Santiago,
  # Asunción, Beirut, Cairo, Tehran — the hour it repeats was filed under the
  # previous date, and now belongs to the new one. This files those readings
  # again, once, on the way through, the way the day-vector backfill did
  # (`:stable` promises an update that needs no human, SPEC §13.4).
  #
  # Everyone else's clock goes back at 02:00 or 03:00 and changes no date:
  # for them there is nothing to read and nothing is written. Only `day` and
  # `day_stats` change; no reading's time is touched.
  def up
    return say "no account yet" if User.sole_user.nil?

    days = Zones::Refile.held_stretches!
    say days.empty? ? "no clock goes back at midnight here; nothing to re-file" :
                      "re-filed #{days.length} days around midnight clock changes"
  end

  # Nothing was lost: the repeated hour sits one date later than it did, and
  # the readings themselves are as they were.
  def down
    say "nothing to undo: rows are filed by the rule the code runs"
  end
end
