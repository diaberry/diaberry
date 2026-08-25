class AddCountCarbsToUsers < ActiveRecord::Migration[8.1]
  def change
    # Nullable on purpose, and NULL is not "off". Some people count carbs and
    # some never will, and asking during onboarding is one more question for a
    # setting the data already answers — so NULL means "decide from the data"
    # and the column only ever holds a value the user chose themselves
    # (SPEC §4.8).
    add_column :users, :count_carbs, :boolean
  end
end
