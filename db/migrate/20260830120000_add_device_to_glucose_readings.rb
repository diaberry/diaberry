class AddDeviceToGlucoseReadings < ActiveRecord::Migration[8.1]
  def change
    # What sent the reading - "Dexcom G7", "loop://Mia's iPhone". Nullable and
    # additive: Sidecar rows fill it from the next sync, and nothing reads it
    # until the read door serves followers who expect the field (SPEC §3.4).
    add_column :glucose_readings, :device, :string
  end
end
