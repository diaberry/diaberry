# "Looks better so far" and "Looks lower so far" are gone: a direction nobody
# can stand behind says nothing, and against a planted change of *nothing at
# all* one of those two badges came up on three runs in five (SPEC §8.4.3,
# §12). What they were is a coin toss — the run moved and the length could not
# prove it — and that is now what they are called.
#
# The verdict lives in two places on a row: the column the index reads, and the
# copy of it inside `verdict_data`, which is what the row's sentence is built
# from. Both, or the sentence and the badge disagree.
class CollapseLeaningVerdicts < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      UPDATE experiments
         SET verdict = 'coin_toss',
             verdict_data = json_set(verdict_data, '$.verdict', 'coin_toss')
       WHERE verdict IN ('better_so_far', 'lower_so_far')
    SQL
  end

  # A merged lean cannot be told from a run that was always a coin toss: the
  # direction is still in `delta` and `ahead_pct`, but which of the two rules
  # produced the verdict is not recorded anywhere. Re-deciding the run is the
  # way back, not a migration.
  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
