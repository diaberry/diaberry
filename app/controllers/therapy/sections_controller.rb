module Therapy
  # "Keep Trio's defaults for these 23" (SPEC §8.11.6).
  #
  # **An empty Therapy page is not an empty page.** Class two and three rows —
  # the ones the loop app ships a value for — are already correct on a fresh
  # install, so a section offers to confirm the lot in one tap rather than
  # making the user open twenty-three rows and press Save on each.
  #
  # It writes **nothing** to the timeline. It only exists before the start, and
  # everything the user settled before the start is one line there: *"You
  # wrote your settings down"*. Three sections confirmed in three taps used to
  # be three lines above the origin on its own day, and the same-day warning
  # counted them as changes (2026-09-10).
  class SectionsController < ApplicationController
    include TherapySheet

    def keep_defaults
      section = @sheet.tree.section(params[:id])
      raise ActionController::RoutingError, "Not Found" if section.nil?

      confirm!(section) unless @sheet.started?
      redirect_to therapy_path(back_params)
    end

    private

    # A first-run affordance only: once tracking has started, a default row is
    # changed through the change sheet like any other.
    def confirm!(section)
      standing = @sheet.settings.where(key: section.rows.map(&:key), state: "default")
      return unless standing.exists?

      # `changed_on` stays nil: the user confirmed these values, they did not
      # change them, so the sheet must not claim a date it does not have.
      standing.update_all(state: "own", updated_at: Time.current)
    end

    def back_params
      @window.to_params.merge(section: params[:id].presence).compact
    end
  end
end
