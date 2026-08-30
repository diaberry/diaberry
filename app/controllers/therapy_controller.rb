# The settings the loop runs on - basal schedule, ratios, targets - read from
# the profile the AID uploads (SPEC §8.3). A tab and nothing behind it yet: the
# profile document only starts arriving with the write door, so the honest
# thing to show until then is that there is nothing to show.
class TherapyController < ApplicationController
  before_action :load_window

  def show
  end
end
