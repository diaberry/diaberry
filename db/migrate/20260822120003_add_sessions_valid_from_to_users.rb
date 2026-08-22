class AddSessionsValidFromToUsers < ActiveRecord::Migration[8.1]
  def change
    # Cookie sessions cannot be revoked one by one, so removing a passkey used
    # to leave that device signed in for the rest of its thirty days. Every
    # session older than this timestamp is refused, which turns "remove this
    # passkey" into the logout it already looked like (SPEC §6.1).
    add_column :users, :sessions_valid_from, :datetime
  end
end
