class CreateDevices < ActiveRecord::Migration[8.1]
  # A signed-in device, one row per sign-in. Until now a session was only an
  # encrypted cookie, which cannot be listed or cancelled one device at a time —
  # so "sign my stolen Mac out from my phone" was answered with a single line on
  # the user (`sessions_valid_from`) that cut every other device at once, and
  # only ever as a side effect of deleting a passkey. The row is what makes the
  # question answerable: the cookie carries nothing but its token (SPEC §6.1).
  def change
    create_table :devices do |t|
      t.references :user, null: false, foreign_key: true, index: true
      # Which credential opened this session, so removing a passkey can end
      # exactly the sessions it signed in. Null for a recovery link, which is
      # the one way in that uses no passkey at all.
      t.references :passkey, null: true, foreign_key: { on_delete: :cascade }, index: true

      t.string :token, null: false
      t.string :name, null: false
      t.string :browser
      # 🔒 Where from and what with: personal, and never queried by value.
      t.text :ip_address
      t.text :user_agent

      t.datetime :authenticated_at, null: false
      t.datetime :last_seen_at, null: false
      t.timestamps
    end

    add_index :devices, :token, unique: true
    add_index :devices, :last_seen_at

    # The line the table replaces. Every device it would have cut is now a row
    # that can be deleted on its own.
    remove_column :users, :sessions_valid_from, :datetime
  end
end
