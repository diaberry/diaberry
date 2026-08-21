# Shared by the desk itself and by anything that re-renders part of it.
module AppointmentDesk
  extend ActiveSupport::Concern

  private

  def load_desk
    @questions = Question.ordered.to_a
    @last_visit = Appointment.newest_first.first
    @archive = Appointment.newest_first.to_a
    @snapshot = Appointments::Snapshot.new(@window, user: Current.user)
    @rail = Rail.new(Glucose::Aggregate.for_window(@window), units: Current.user.units,
                     low: Current.user.low_mgdl, high: Current.user.high_mgdl)
  end
end
