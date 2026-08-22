# The next visit: what to ask, what was said last time, and the button that
# freezes it all into an archived visit (SPEC §8.5).
class AppointmentDeskController < ApplicationController
  include AppointmentDesk

  before_action :load_window
  before_action :load_period
  before_action :load_desk

  def show
  end
end
