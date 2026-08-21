class CreateReports < ActiveRecord::Migration[8.0]
  def change
    create_table :reports do |t|
      t.string :title, null: false
      t.string :preset, null: false, default: "custom"
      t.json   :sections, null: false
      t.date   :period_start, null: false
      t.date   :period_end,   null: false
      t.text   :questions_snapshot   # encrypted

      t.timestamps
    end
  end
end
