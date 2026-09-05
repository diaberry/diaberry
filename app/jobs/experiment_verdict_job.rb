# The nightly pass that answers the runs that have finished (SPEC §8.4.3, §10).
#
# Written once: an experiment that already carries a verdict is skipped, so a
# run's answer cannot change under the person after they have read it. That is
# also what makes this idempotent — running it twice does nothing the second
# time.
class ExperimentVerdictJob < ApplicationJob
  queue_as :low

  # With an id: a change made in the past, whose answer already exists and
  # should not wait until two in the morning. Without: every run that finished.
  def perform(experiment_id = nil)
    scope = Experiment.kept.running
    scope = scope.where(id: experiment_id) if experiment_id

    scope.find_each { it.decide! if it.ready? && it.verdict.nil? }
  end
end
