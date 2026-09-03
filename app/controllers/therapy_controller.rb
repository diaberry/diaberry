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
end
