class CreateGlucoseReadings < ActiveRecord::Migration[8.0]
  def change
    create_table :glucose_readings do |t|
      t.datetime :measured_at, null: false
      t.integer  :value_mgdl,  null: false
      t.string   :trend
      t.string   :source_uid,  null: false
      t.date     :day,         null: false

      t.timestamps
    end
    add_index :glucose_readings, :measured_at
    add_index :glucose_readings, :source_uid, unique: true
    add_index :glucose_readings, [ :day, :measured_at ]
  end
end
