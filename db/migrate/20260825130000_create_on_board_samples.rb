class CreateOnBoardSamples < ActiveRecord::Migration[8.1]
  def change
    # One row per `devicestatus` document the loop uploaded: the six numbers
    # worth keeping out of a 3–5 KB document (SPEC §3.6b, §5.8). No `raw`
    # column — the bulk of each document is four BG forecasts of 40-odd floats
    # each, and Diaberry has nothing to do with a forecast. At ~551 documents a
    # day, storing them would cost ~700 MB a year to hold data no screen reads.
    create_table :on_board_samples do |t|
      t.datetime :sampled_at, null: false
      t.date     :day,        null: false
      t.float    :iob,        null: false
      t.float    :basal_iob
      t.float    :bolus_iob
      t.float    :cob
      t.string   :device
      t.string   :source_uid, null: false

      t.timestamps
    end
    # Timestamps are not unique here — the loop uploads in bursts of two a few
    # seconds apart, and identical ones have been observed carrying distinct
    # `_id`s (lib/reference/NIGHTSCOUT-DATA.md §4). The uniqueness that matters
    # is the document's own id, which is also what makes a re-sync idempotent.
    add_index :on_board_samples, :source_uid, unique: true
    add_index :on_board_samples, [ :day, :sampled_at ]
  end
end
