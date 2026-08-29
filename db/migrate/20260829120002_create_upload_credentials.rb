class CreateUploadCredentials < ActiveRecord::Migration[8.1]
  def change
    # At most one row, the way `users` is at most one row: this is the single
    # password every AID uploading to this Diaberry uses. The plaintext is
    # never here — only the SHA-256 of each of the two forms a client can put
    # in the api-secret header (SPEC §3.13, §6.6).
    create_table :upload_credentials do |t|
      t.text :sha1_form_digest, null: false
      t.text :sha512_form_digest, null: false
      t.datetime :claimed_at
      t.datetime :rotated_at
      t.datetime :last_upload_at
      t.string :last_upload_device

      t.timestamps
    end
  end
end
