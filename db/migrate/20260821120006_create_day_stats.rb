class CreateDayStats < ActiveRecord::Migration[8.0]
  def change
    create_table :day_stats do |t|
      t.date    :day, null: false
      t.integer :readings_count, null: false, default: 0
      t.integer :expected_count, null: false, default: 288
      t.float   :avg_mgdl
      t.float   :sd_mgdl
      t.integer :min_mgdl
      t.integer :max_mgdl
      t.float   :pct_vlow,   null: false, default: 0.0
      t.float   :pct_low,    null: false, default: 0.0
      t.float   :pct_target, null: false, default: 0.0
      t.float   :pct_high,   null: false, default: 0.0
      t.float   :pct_vhigh,  null: false, default: 0.0
      t.float   :bolus_units, null: false, default: 0.0
      t.float   :basal_units, null: false, default: 0.0
      t.float   :carbs_g,     null: false, default: 0.0
      t.float   :auto_pct
      t.float   :sensor_pct,  null: false, default: 0.0
      t.float   :range_low_mgdl,  null: false
      t.float   :range_high_mgdl, null: false

      t.timestamps
    end
    add_index :day_stats, :day, unique: true
  end
end
