class ReplaceDiabetesTypeWithDiagnosedOn < ActiveRecord::Migration[8.1]
  # The type is gone from the product: it decided nothing on any screen, and a
  # report that names it says something about the person that the numbers
  # beside it do not. What replaces it is the one fact a clinician does read -
  # when this started (SPEC §3.1).
  #
  # The year becomes the first of January, which is the only part of the year
  # the old number ever told us.
  def up
    add_column :users, :diagnosed_on, :text
    add_column :users, :setup_finished_at, :datetime

    # Through the model, so Active Record Encryption writes it as a 🔒 column
    # rather than as plaintext the next read would fail to decrypt.
    User.reset_column_information
    User.find_each do |user|
      user.update_columns(setup_finished_at: user.created_at)
      date = User.diagnosed_on_from_year(user.read_attribute(:diagnosis_year))
      user.update!(diagnosed_on: date) if date
    end

    remove_column :users, :diabetes_type
    remove_column :users, :diagnosis_year
  end

  def down
    add_column :users, :diabetes_type, :string
    add_column :users, :diagnosis_year, :integer

    User.reset_column_information
    User.find_each do |user|
      user.update_columns(diagnosis_year: user.diagnosed_on&.year)
    end

    remove_column :users, :diagnosed_on
    remove_column :users, :setup_finished_at
  end
end
