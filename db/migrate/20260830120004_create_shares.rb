class CreateShares < ActiveRecord::Migration[8.1]
  def change
    # One row per person or device that can read your glucose (SPEC §3.15).
    #
    # `token` is kept as well as its digest, and encrypted: the invite page and
    # the device panel have to be able to print the address after the row is
    # created, and a digest cannot be turned back into a link. It sits at the
    # same standing as the Nightscout secret already does (SPEC §6.3).
    create_table :shares do |t|
      t.text :name, null: false
      t.string :kind, null: false
      t.string :icon
      t.text :token, null: false
      t.string :token_digest, null: false
      t.datetime :first_fetched_at
      t.datetime :last_fetched_at

      t.timestamps
      t.index :token_digest, unique: true
    end

    add_check_constraint :shares, "kind IN ('person', 'device')", name: "shares_kind_is_known"
    add_check_constraint :shares,
                         "icon IS NULL OR icon IN ('display', 'phone', 'watch', 'tablet')",
                         name: "shares_icon_is_known"
  end
end
