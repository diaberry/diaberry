class AddTourFinishedAtToUsers < ActiveRecord::Migration[8.1]
  # The one thing the onboarding tour keeps (SPEC §8.13): that it is over for
  # this person, whether they finished it, said they already knew, or left it
  # halfway. nil is "never offered or not yet answered", which is what the
  # popup is drawn for.
  #
  # Nullable and not backfilled. An account that exists today will be offered
  # the tour once; the app is in alpha with one tester, and asking is cheaper
  # than guessing who has seen what.
  def change
    add_column :users, :tour_finished_at, :datetime
  end
end
