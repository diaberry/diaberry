class AddRecoveryNonceToUsers < ActiveRecord::Migration[8.1]
  def change
    # What makes the recovery link single-use: the nonce inside the signed
    # token has to match the one held here, and spending it clears the column
    # (SPEC §6.1). Not health data and not a credential — it is worthless
    # without the signing key — so it stays plain.
    add_column :users, :recovery_nonce, :string
  end
end
