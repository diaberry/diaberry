# Shared by the desk itself and by anything that re-renders part of it.
module AppointmentDesk
  extend ActiveSupport::Concern

  private

  def load_desk
    @questions = Question.ordered.to_a
    filed = Appointment.newest_first.to_a
    # "Last time" is the most recent visit; "Archive" is everything older. The
    # archive used to list all of them, so with one filed visit the same record
    # appeared twice on one screen (SPEC §8.5).
    @last_visit = filed.first
    @older_visits = filed.drop(1)
    @rail = Rail.new(Glucose::Aggregate.for_window(@window), units: Current.user.units,
                     low: Current.user.low_mgdl, high: Current.user.high_mgdl)
  end
end
