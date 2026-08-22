class ApplicationJob < ActiveJob::Base
  # Solid Queue does not retry on its own: without this, one raised error — a
  # busy database, a connection reset the client could not classify — ends a
  # job silently and forever, while the profile page keeps its green dot.
  # Every job here is idempotent (upserts, recomputes, prunes), so a blanket
  # retry is safe. After the third failure the job lands in
  # solid_queue_failed_executions, which CleanupJob keeps bounded.
  retry_on StandardError, wait: :polynomially_longer, attempts: 3

  discard_on ActiveJob::DeserializationError
end
