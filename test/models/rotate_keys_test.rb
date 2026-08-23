require "test_helper"

# `diaberry:rotate_keys` is how an install predating the derived-key scheme
# leaves Rails credentials behind (SPEC §6.3). It will run against somebody's
# real medical record, so what matters is proved here: after it runs, every
# 🔒 column reads back only under the derived keys, and running it twice is
# harmless.
class RotateKeysTest < ActiveSupport::TestCase
  setup do
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("diaberry:rotate_keys")
  end

  test "re-encrypts every 🔒 column from the booted keys to the derived keys" do
    user = create_user(name: "Mia Molvik")
    question = Question.create!(text: "Why the dawn spikes?")

    rotate!

    # The test suite's fixed keys — what this process booted with — no longer
    # open the rows.
    assert_raises(ActiveRecord::Encryption::Errors::Decryption) { User.find(user.id).name }

    # The keys a SECRET_KEY_BASE-only boot would derive do.
    with_derived_keys do
      assert_equal "Mia Molvik", User.find(user.id).name
      assert_equal "Why the dawn spikes?", Question.find(question.id).text
    end
  end

  # An interrupted rotation is re-run; the second pass must decrypt rows that
  # are already on the new keys (the provider carries both) and end in the
  # same place.
  test "running it again loses nothing" do
    user = create_user(name: "Mia Molvik")

    rotate!
    rotate!

    with_derived_keys do
      assert_equal "Mia Molvik", User.find(user.id).name
    end
  end

  private

  # SECRET_KEY_BASE is passed the way an operator would pass it — the task
  # refuses to derive from a secret it cannot see in the environment. The
  # value is this boot's own secret, so the derived keys the task writes are
  # the ones `Diaberry.derived_encryption_keys` computes below.
  def rotate!
    task = Rake::Task["diaberry:rotate_keys"]
    task.reenable
    with_env("QUIET" => "1", "SECRET_KEY_BASE" => Rails.application.secret_key_base) { task.invoke }
  end

  # The provider a fresh boot would build from the derived config values.
  def with_derived_keys(&block)
    derived = Diaberry.derived_encryption_keys
    secret = ActiveSupport::KeyGenerator.new(derived[:primary_key],
                                             hash_digest_class: ActiveRecord::Encryption.config.hash_digest_class)
                                        .generate_key(derived[:key_derivation_salt],
                                                      ActiveRecord::Encryption.cipher.key_length)
    provider = ActiveRecord::Encryption::KeyProvider.new(ActiveRecord::Encryption::Key.new(secret))
    ActiveRecord::Encryption.with_encryption_context(key_provider: provider, &block)
  end
end
