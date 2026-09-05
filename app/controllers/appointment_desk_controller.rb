# The next visit: what to ask, what was said last time, and the button that
# freezes it all into an archived visit (SPEC §8.5).
class AppointmentDeskController < ApplicationController
  include AppointmentDesk

  before_action :load_window
  before_action :load_period
  before_action :load_desk

  def show
    @experiment_form = experiment_form
  end

  private

  # Door three (SPEC §8.5): the same card Patterns uses, opened here rather
  # than there. A month by default — long enough that a verdict is likely
  # before the next visit.
  def experiment_form
    return nil unless params[:experiment] == "new"

    Patterns::ExperimentForm.new(text: flash[:experiment_prefill], days: 30,
                                 source: "appointment", back: "appointment_desk",
                                 note: I18n.t("patterns.experiments.clinic_note"),
                                 running_count: Experiment.kept.running.count)
  end
end
