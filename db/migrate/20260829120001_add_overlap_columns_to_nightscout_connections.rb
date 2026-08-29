class AddOverlapColumnsToNightscoutConnections < ActiveRecord::Migration[8.1]
  def change
    # The two columns that let a Nightscout row be temporary. Sidecar leaves
    # both alone and reads forever; Default keeps the row only for an overlap
    # (read_until) or only for the one history import (forget_after_import),
    # after which the address and secret are gone from Diaberry (SPEC §3.3).
    add_column :nightscout_connections, :read_until, :datetime
    add_column :nightscout_connections, :forget_after_import, :boolean, null: false, default: false
  end
end
