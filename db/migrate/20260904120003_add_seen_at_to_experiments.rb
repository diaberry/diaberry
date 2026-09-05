# When the person read the answer (SPEC §3.21, §7.2). Nothing notifies — no
# push, no mail, no badge — but nothing hides either: a verdict nobody has seen
# is announced by the one status line above the card, on every page but the one
# it points at.
#
# The index is what makes that affordable: the line is computed on every render
# that draws the header, the same standing as the loop light's own query.
class AddSeenAtToExperiments < ActiveRecord::Migration[8.1]
  def change
    add_column :experiments, :seen_at, :datetime
    add_index :experiments, [ :state, :verdict, :seen_at ]
  end
end
