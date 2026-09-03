# The settings the loop runs on, kept by hand, and a timeline of every change
# to them (SPEC §8.11).
#
# **Nothing here syncs.** Diaberry cannot read a phone's settings, so this page
# is not a mirror of the pump: the value on screen is whatever the user last
# typed. The sheet exists so the timeline can be written cheaply, and the
# timeline is the actual product.
class TherapyController < ApplicationController
  before_action :load_window
  before_action :require_an_aid_app

  def show
    @sheet = Therapy::Sheet.current
    @page = Therapy::Page.new(@sheet, params: params, units: Current.user.units)
    @rail = Rail.new(Glucose::Aggregate.for_window(@window), units: Current.user.units,
                     low: Current.user.low_mgdl, high: Current.user.high_mgdl)
  end

  private

  # Sidecar mode never learns what is behind the Nightscout it reads, so there
  # is no app to keep a sheet for. The tab is not drawn either — a page that
  # pretended otherwise would be worse than no page.
  def require_an_aid_app
    return if Current.user&.aid_app.present?

    redirect_to diary_path(@window.to_params)
  end
end
