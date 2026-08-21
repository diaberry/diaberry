class CreateAppointments < ActiveRecord::Migration[8.0]
  def change
    create_table :appointments do |t|
      t.date   :visited_on, null: false
      t.string :period_label
      t.json   :stats_snapshot
      t.text   :questions_text     # encrypted
      t.text   :agreed_text        # encrypted

      t.timestamps
    end
    add_index :appointments, :visited_on
  end
end
