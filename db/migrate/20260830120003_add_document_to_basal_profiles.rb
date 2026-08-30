class AddDocumentToBasalProfiles < ActiveRecord::Migration[8.1]
  def change
    # The whole profile document beside the schedule we derive from it. A
    # follower app wants the ratios and the targets too, and rebuilding them
    # from a basal schedule is not possible (SPEC §3.6). Nil on rows imported
    # before this, until the next sync re-upserts them.
    add_column :basal_profiles, :document, :text
  end
end
