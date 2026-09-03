module Therapy
  # Writing one setting down (SPEC §8.11.3).
  #
  # The date line, the same-day warning and the timeline entry are the next
  # task; what this does today is the patch itself, so the Save button the
  # change sheet renders is a button that works.
  class SettingsController < ApplicationController
    before_action :load_window
    before_action :require_an_aid_app
    before_action :load_row

    def update
      Therapy::Change.record!(sheet: @sheet, key: params[:key], value: params[:value],
                              extra: extra_params, units: Current.user.units,
                              reason: params[:reason])
      redirect_to therapy_path(back_params)
    rescue Therapy::Change::NotAChange
      # Nothing the reader could see moved, so nothing is written and the sheet
      # simply closes. The editor's own `dirty` gate means this is only
      # reachable by a hand-made request.
      redirect_to therapy_path(back_params)
    end

    private

    def require_an_aid_app
      redirect_to diary_path(@window.to_params) if Current.user&.aid_app.blank?
    end

    def load_row
      @sheet = Therapy::Sheet.current
      @row = @sheet&.setting(params[:key])&.row(@sheet.tree)
      raise ActionController::RoutingError, "Not Found" if @row.nil?
    end

    # Everything an editor can send besides the single value: a range's top, a
    # `boolnum`'s toggle, an enum's typed alternative, a schedule's segments.
    def extra_params
      {
        high: params[:high], on: params[:on], other: params[:other],
        steps: Array(params[:steps]).map { it.permit(:t, :v, :high).to_h }
      }
    end

    def back_params = @window.to_params.merge(section: params[:section].presence).compact
  end
end
