class AddSourceModeToUsers < ActiveRecord::Migration[8.1]
  def change
    # Existing installs are Sidecar by definition: they got here by handing
    # Diaberry a Nightscout address, and nothing else can have written their
    # readings. Default mode is the new door, and nobody is behind it yet
    # (SPEC §3.1).
    add_column :users, :source_mode, :string, null: false, default: "sidecar"

    # Which AID uploads to us. Nil until the person says, because in Sidecar
    # mode we never learn it — Nightscout is what we talk to, not the pump.
    add_column :users, :aid_app, :string

    add_check_constraint :users,
                         "source_mode IN ('default', 'sidecar')",
                         name: "users_source_mode_is_known"
    add_check_constraint :users,
                         "aid_app IS NULL OR aid_app IN ('trio', 'loop', 'androidaps', 'other')",
                         name: "users_aid_app_is_known"
  end
end
