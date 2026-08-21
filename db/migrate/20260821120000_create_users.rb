class CreateUsers < ActiveRecord::Migration[8.0]
  def change
    create_table :users do |t|
      t.text    :name                          # encrypted
      t.text    :date_of_birth                 # encrypted (cast to :date)
      t.string  :diabetes_type
      t.integer :diagnosis_year
      t.string  :units, null: false, default: "mmol"
      t.float   :low_mgdl,  null: false, default: 70.0
      t.float   :high_mgdl, null: false, default: 180.0
      t.string  :timezone, null: false, default: "UTC"
      t.string  :webauthn_id, null: false
      t.datetime :authenticated_at

      t.timestamps
    end
    add_index :users, :webauthn_id, unique: true
  end
end
