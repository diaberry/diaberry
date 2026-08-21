class CreateBasalProfiles < ActiveRecord::Migration[8.0]
  def change
    create_table :basal_profiles do |t|
      t.datetime :starts_at, null: false
      t.json     :schedule,  null: false
      t.string   :source_uid, null: false

      t.timestamps
    end
    add_index :basal_profiles, :starts_at
    add_index :basal_profiles, :source_uid, unique: true
  end
end
