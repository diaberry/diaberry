module Therapy
  # Editing the timeline in place (SPEC §8.11.4).
  #
  # Three things a user can change about a line they already wrote: the reason,
  # the day it happened, and whether it is there at all. No `create` — an entry
  # is written by saving a setting, never by hand.
  class ChangesController < ApplicationController
    include TherapySheet

    before_action :load_change

    def update
      params[:on].present? ? redate! : @change.update!(reason: params[:reason].presence)
      redirect_to therapy_path(back_params)
    end

    # **The setting's value is untouched.** Removing a line removes the history
    # of a change, not the change: the sheet still says what the setting is,
    # because it still is that.
    def destroy
      @change.destroy!
      redirect_to therapy_path(back_params)
    end

    private

    def load_change
      @change = @sheet&.entries&.find_by(id: params[:id])
      raise ActionController::RoutingError, "Not Found" if @change.nil?
    end

    # A date belongs to the whole day, not to one line: several changes share
    # one dot and one date, and moving that date moves all of them. Anything
    # else would split a day in two under the user's hand.
    def redate!
      wanted = Therapy::DatePicker.new(params: params, today: Current.today).chosen
      return if wanted.nil? || wanted > Current.today

      @sheet.entries.on_day(@change.changed_on).update_all(changed_on: wanted,
                                                           updated_at: Time.current)
    end

    # A folded group of lines that was open stays open: a reason typed into one
    # of its lines should not close it on the person typing.
    def back_params
      @window.to_params.merge(section: params[:section].presence,
                              cluster: params[:cluster].presence).compact
    end
  end
end
