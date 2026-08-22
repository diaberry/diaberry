class HardenSchemaConstraints < ActiveRecord::Migration[8.1]
  def change
    # has_one in the model, one row by construction — now one row by schema.
    # A console or task that created a second connection would otherwise leave
    # has_one picking one of them at random.
    remove_index :nightscout_connections, :user_id
    add_index :nightscout_connections, :user_id, unique: true

    # A strict prefix of the unique [tag_id, day] index: pure write overhead.
    remove_index :day_tags, :tag_id

    # No reader: every occurred_at ordering in the app follows a day filter,
    # which [day, occurred_at] serves. Pure insert cost on every sync batch.
    remove_index :treatments, :occurred_at

    # Treatment has no validations and its rows arrive by upsert_all, which
    # would skip them anyway — this CHECK is the only guard on `kind` that
    # survives a mapper bug. The list is Treatment::KINDS, inlined because a
    # migration must not drift with the constant.
    add_check_constraint :treatments,
                         "kind IN ('bolus', 'smb', 'carbs', 'temp_basal', 'profile_basal', 'note', 'other')",
                         name: "treatments_kind_is_known"
  end
end
