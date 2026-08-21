class CreateTreatments < ActiveRecord::Migration[8.0]
  def change
    create_table :treatments do |t|
      t.datetime :occurred_at, null: false
      t.date     :day,         null: false
      t.string   :kind,        null: false
      t.float    :insulin
      t.float    :carbs
      t.float    :rate
      t.float    :duration_min
      t.boolean  :automatic, null: false, default: false
      t.string   :label
      t.string   :source_uid, null: false
      t.json     :raw

      t.timestamps
    end
    add_index :treatments, :occurred_at
    add_index :treatments, :source_uid, unique: true
    add_index :treatments, [ :day, :occurred_at ]
  end
end
