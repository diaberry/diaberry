# The settings the loop runs on, kept by hand, and a timeline of every change
# to them (SPEC §8.11).
#
# **Nothing here syncs.** Diaberry cannot read a phone's settings, so this page
# is not a mirror of the pump: the value on screen is whatever the user last
# typed. The sheet exists so the timeline can be written cheaply, and the
# timeline is the actual product.
class TherapyController < ApplicationController
  include TherapySheet

  def show
    @page = Therapy::Page.new(@sheet, params: params, units: Current.user.units)
    @timeline = Therapy::Timeline.new(@sheet, units: Current.user.units, params: params)
    @rail = Rail.new(Glucose::Aggregate.for_window(@window), units: Current.user.units,
                     low: Current.user.low_mgdl, high: Current.user.high_mgdl)
  end

  # The first run's one irreversible step (SPEC §8.11.6). From here the
  # timeline exists and every change is recorded.
  #
  # The gate is on all of the class-one rows, deliberately: the user is
  # recording a starting point, and a starting point with holes in it is not
  # one. The button is inert until then, and this refuses too — a hand-made
  # request should not be able to start a sheet the page would not.
  def start
    if !@sheet.started? && @sheet.blank_keys.empty?
      Therapy::Sheet.transaction do
        @sheet.update!(started_on: Current.today)
        @sheet.entries.create!(kind: "origin", changed_on: Current.today)
      end
    end

    redirect_to therapy_path(@window.to_params)
  end
end
