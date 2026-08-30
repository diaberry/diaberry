class CreateDeviceStatusDocuments < ActiveRecord::Migration[8.1]
  def change
    # The ring buffer: the loop's own status documents, whole, for the two
    # hours a follower app might ask about (SPEC §3.14). Everything the diary
    # needs is already distilled into `on_board_samples`, so nothing in the
    # app ever reads this table - it exists only to be served back out.
    create_table :device_status_documents do |t|
      t.datetime :recorded_at, null: false
      t.string :device
      t.string :source_uid, null: false
      t.text :document, null: false

      t.timestamps
      t.index :recorded_at
      t.index :source_uid, unique: true
    end
  end
end
