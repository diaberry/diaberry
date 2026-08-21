class CreateNightscoutConnections < ActiveRecord::Migration[8.0]
  def change
    create_table :nightscout_connections do |t|
      t.references :user, null: false, foreign_key: true
      t.text     :url             # encrypted
      t.text     :api_secret      # encrypted
      t.string   :auth_kind
      t.string   :status, null: false, default: "unverified"
      t.datetime :last_synced_at
      t.string   :last_error
      t.datetime :oldest_data_at
      t.boolean  :empty_source, null: false, default: false
      t.string   :timezone

      t.timestamps
    end
  end
end
