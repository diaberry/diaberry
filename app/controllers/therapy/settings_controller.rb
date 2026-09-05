module Therapy
  # Writing one setting down (SPEC §8.11.3).
  #
  # One transaction: the setting is patched and — only once tracking has
  # started — an entry is appended. The response is a redirect rather than a
  # turbo stream, which is the plainer half of the two and the right one here:
  # there is nothing else half-typed on this page to protect, the URL then says
  # which section is open, and the timeline below re-renders with it.
  class SettingsController < ApplicationController
    include TherapySheet

    before_action :load_row

    def update
      entry = Therapy::Change.record!(sheet: @sheet, key: params[:key], value: params[:value],
                                      extra: extra_params, units: Current.user.units,
                                      reason: params[:reason], on: chosen_date)
      start_watching(entry) if entry && params[:monitor].present?
      redirect_to therapy_path(back_params)
    rescue Therapy::Change::NotAChange
      # Nothing the reader could see moved, so nothing is written and the sheet
      # simply closes. The editor's own `dirty` gate means this is only
      # reachable by a hand-made request.
      redirect_to therapy_path(back_params)
    end

    private

    # Door two (SPEC §8.4.3): the change is logged either way, and this is the
    # difference between logging it and finding out what it did. The status
    # line says so, and carries the way back to the tab that will answer.
    def start_watching(entry)
      experiment = Experiment.monitor!(entry, sheet: @sheet, units: Current.user.units)
      flash[:experiment_started] = {
        "text" => I18n.t("patterns.experiments.started",
                         end: I18n.l(experiment.end_on, format: "%-d %B")),
        "see_it" => true
      }
    end

    def load_row
      @row = @sheet&.setting(params[:key])&.row(@sheet.tree)
      raise ActionController::RoutingError, "Not Found" if @row.nil?
    end

    # Today unless the user said otherwise, and never a day that has not
    # happened: the calendar disables the future, and a hand-made request that
    # names one is read as today rather than refused.
    def chosen_date
      picked = Therapy::DatePicker.new(params: params, today: Current.today).chosen
      picked && picked <= Current.today ? picked : Current.today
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
