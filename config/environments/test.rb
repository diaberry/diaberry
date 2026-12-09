# The test environment is used exclusively to run your application's
# test suite. You never need to work with it otherwise. Remember that
# your test database is "scratch space" for the test suite and is wiped
# and recreated between test runs. Don't rely on the data there!

Rails.application.configure do
  # Fixed, public encryption keys for the test suite. They are safe to commit
  # precisely because they protect nothing: the test database is rebuilt on
  # every run and never holds a real reading. Setting them here rather than
  # deriving them from a real secret means CI needs no secret at all, so the
  # SECRET_KEY_BASE that unlocks actual health data never has to leave the
  # machine that holds it (SPEC §6.3). A fresh clone can run `bin/rails test`
  # with nothing to set up.
  config.active_record.encryption.primary_key = "test-suite-primary-key-not-secret"
  config.active_record.encryption.deterministic_key = "test-suite-determin-key-not-secret"
  config.active_record.encryption.key_derivation_salt = "test-suite-derivation-salt-not-sec"

  # Settings specified here will take precedence over those in config/application.rb.

  # While tests run files are not watched, reloading is not necessary.
  config.enable_reloading = false

  # Eager loading loads your entire application. When running a single test locally,
  # this is usually not necessary, and can slow down your test suite. However, it's
  # recommended that you enable it in continuous integration systems to ensure eager
  # loading is working properly before deploying your code.
  config.eager_load = ENV["CI"].present?

  # Configure public file server for tests with cache-control for performance.
  config.public_file_server.headers = { "cache-control" => "public, max-age=3600" }

  # Show full error reports.
  config.consider_all_requests_local = true
  # Backfill progress and AGP memoisation both go through the cache, so tests
  # need a real one — just not a shared one.
  config.cache_store = :memory_store

  # `Account.erase!` deletes the database snapshots, the backup archives and the
  # diary a restore set aside, on the volume (SPEC §6.5). The test database sits
  # in the same `storage/` as a developer's own backups and restores, so every
  # test that erases the account is pointed here instead, where there is nothing
  # to lose.
  config.x.copies.snapshots_dir = Rails.root.join("tmp/copies/snapshots")
  config.x.copies.backups_dir = Rails.root.join("tmp/copies/backups")
  config.x.copies.database_dir = Rails.root.join("tmp/copies/database")
  config.x.copies.recipient_path = Rails.root.join("tmp/copies/backup_recipient")

  # Render exception templates for rescuable exceptions and raise for other exceptions.
  config.action_dispatch.show_exceptions = :rescuable

  # Disable request forgery protection in test environment.
  config.action_controller.allow_forgery_protection = false

  # Store uploaded files on the local file system in a temporary directory.
  config.active_storage.service = :test

  # Tell Action Mailer not to deliver emails to the real world.

  # Print deprecation notices to the stderr.
  config.active_support.deprecation = :stderr

  # Raises error for missing translations.
  # config.i18n.raise_on_missing_translations = true

  # Annotate rendered view with file names.
  # config.action_view.annotate_rendered_view_with_filenames = true

  # Raise error when a before_action's only/except options reference missing actions.
  config.action_controller.raise_on_missing_callback_actions = true
end
