class AddBetaNoticeClosedAtToTherapySheets < ActiveRecord::Migration[8.1]
  # The Loop and AndroidAPS sheets carry a notice that their settings list is
  # in beta (SPEC §8.11.9). It stays until the user closes it, and the close is
  # kept on the sheet it was made on rather than on the account: switching app
  # makes a new sheet, and a new app's list has its own claim to make.
  #
  # Nullable and not backfilled. nil is "not closed yet", which is the right
  # answer for every sheet that already exists: an installed Loop or AndroidAPS
  # user has never been told, so their next visit is the first.
  def change
    add_column :therapy_sheets, :beta_notice_closed_at, :datetime
  end
end
