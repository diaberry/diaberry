# The setup screen could say "your app has not sent us anything" while the
# door was turning its password down every five minutes. This is the fact it
# needs to say the true thing instead (SPEC §3.13, §8.1).
class AddLastRefusedAtToUploadCredentials < ActiveRecord::Migration[8.0]
  def change
    add_column :upload_credentials, :last_refused_at, :datetime
  end
end
