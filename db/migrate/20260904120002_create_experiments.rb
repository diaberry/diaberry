# One deliberate change, watched for a fixed run, and an honest answer about
# what it did (SPEC §3.21, §8.4.3). The thing you cannot do in any diabetes app
# today.
#
# `text` and `note` are encrypted: what a person is trying, and why, is as much
# a fact about them as a glucose reading (SPEC §6.3).
#
# Nothing here is ever destroyed — `deleted_at` is set instead — because a
# closed experiment is still a change that happened, and the next experiment
# needs to know it collided with this one.
class CreateExperiments < ActiveRecord::Migration[8.1]
  def change
    create_table :experiments do |t|
      t.text :text, null: false            # 🔒 what is being tried
      t.text :note                         # 🔒 what made them try it

      t.string :window, null: false        # which part of the day is watched
      t.integer :days, null: false         # how long the run is
      t.date :started_on, null: false

      t.string :state, null: false, default: "running"
      # Why it closed: archived (the verdict was read) or stopped (given up on).
      t.string :outcome

      t.string :verdict
      t.json :verdict_data
      t.date :decided_on

      # Which door it came in by, and from which pattern if that was the door.
      t.string :source, null: false, default: "manual"
      t.string :pattern_rule
      t.json :therapy_change_ids
      t.integer :appointment_id

      t.datetime :deleted_at

      t.timestamps
    end

    # The four windows the form offers and the four run lengths, at the
    # database rather than only in the model: a window the arithmetic has no
    # hours for would decide a verdict against nothing.
    add_check_constraint :experiments,
                         "window IN ('all', 'mornings', 'afternoons', 'evenings', 'nights')",
                         name: "experiments_window_is_known"
    add_check_constraint :experiments, "days IN (7, 14, 30, 90)",
                         name: "experiments_days_is_a_run_length"
    add_check_constraint :experiments, "state IN ('running', 'closed')",
                         name: "experiments_state_is_known"

    # The job walks running experiments in start order; the soft-delete index
    # keeps `kept` off a table scan once there is a history.
    add_index :experiments, [ :state, :started_on ]
    add_index :experiments, :deleted_at
  end
end
