# v3's delta sync pages by when the server last touched a row, not by when the
# reading was taken (SPEC §5.16): `GET /api/v3/lastModified` is one
# `MAX(updated_at)` per table, and every `history/{from}` is a range scan on
# the same column. Neither is a multi-day query — both are windowed by the
# client's own checkpoint — so the rule in SPEC §11 is untouched; these are
# simply the indexes those two questions need on a table holding five years.
class IndexUpdatedAtForV3History < ActiveRecord::Migration[8.1]
  TABLES = %i[glucose_readings treatments on_board_samples basal_profiles
              device_status_documents].freeze

  def change
    TABLES.each { add_index it, :updated_at }
  end
end
