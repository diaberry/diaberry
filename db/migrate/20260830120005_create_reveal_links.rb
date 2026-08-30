class CreateRevealLinks < ActiveRecord::Migration[8.1]
  def change
    # Invites and both self-links, in one table (SPEC §3.16). Every column and
    # the whole reveal / bind / fifteen-minute rule is identical across the
    # three kinds, so the rule is written once.
    create_table :reveal_links do |t|
      t.string :kind, null: false
      t.references :share, foreign_key: { on_delete: :cascade }
      t.string :token_digest, null: false
      t.datetime :expires_at, null: false
      t.datetime :revealed_at
      t.string :browser_key_digest
      # upload_setup only: the upload password is not stored anywhere else, so
      # the link holds it for its seven-day life and the sweep nulls it.
      t.text :secret
      t.string :app_label

      t.timestamps
      t.index :token_digest, unique: true
    end

    add_check_constraint :reveal_links,
                         "kind IN ('invite', 'share_setup', 'upload_setup')",
                         name: "reveal_links_kind_is_known"
  end
end
