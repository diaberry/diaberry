class CreateQuestions < ActiveRecord::Migration[8.0]
  def change
    create_table :questions do |t|
      t.text    :text, null: false      # encrypted
      t.boolean :done, null: false, default: false
      t.integer :position, null: false, default: 0

      t.timestamps
    end
  end
end
