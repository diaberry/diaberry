class CacheNightscoutCapabilities < ActiveRecord::Migration[8.1]
  def change
    # The probe's conclusions (which entries endpoint answers, whether date
    # filters work) — facts about the instance, not health data, so plain json.
    add_column :nightscout_connections, :capabilities, :json
  end
end
