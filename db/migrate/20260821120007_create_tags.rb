class CreateTags < ActiveRecord::Migration[8.0]
  def change
    create_table :tags do |t|
      t.string  :name, null: false
      t.integer :position, null: false, default: 0

      t.timestamps
    end
    add_index :tags, "LOWER(name)", unique: true, name: "index_tags_on_lower_name"

    create_table :day_tags do |t|
      t.references :tag, null: false, foreign_key: true
      t.date :day, null: false

      t.timestamps
    end
    add_index :day_tags, [ :tag_id, :day ], unique: true
    add_index :day_tags, :day
  end
end
