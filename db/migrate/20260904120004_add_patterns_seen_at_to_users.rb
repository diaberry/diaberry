# When Patterns was last opened (SPEC §3.1, §8.4.4).
#
# The tab is not a daily habit — people with type 1 have enough of those — so
# it defaults to the stretch since the last visit rather than always to a
# fortnight. Somebody who comes back after five weeks lands on the month they
# missed instead of the two weeks they happened to be shown.
class AddPatternsSeenAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :patterns_seen_at, :datetime
  end
end
