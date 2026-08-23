require "test_helper"

# The whole point of SPEC §6.3's derived keys: a fresh install boots
# production from a single injected SECRET_KEY_BASE — no config/master.key, no
# credentials to edit. Proved for real: the working tree is copied the way a
# fresh clone would arrive (tracked files only, so credentials.yml.enc is
# there but the gitignored master key is not) and production is booted in a
# subprocess with nothing but SECRET_KEY_BASE set.
class SingleSecretBootTest < ActiveSupport::TestCase
  CHECK = <<~RUBY
    derived = Diaberry.derived_encryption_keys
    config = ActiveRecord::Encryption.config
    raise "primary key not derived from SECRET_KEY_BASE" unless config.primary_key == derived[:primary_key]
    raise "derivation salt not derived from SECRET_KEY_BASE" unless config.key_derivation_salt == derived[:key_derivation_salt]
    ciphertext = ActiveRecord::Encryption.encryptor.encrypt("canary")
    raise "round trip failed" unless ActiveRecord::Encryption.encryptor.decrypt(ciphertext) == "canary"
    # SSL is forced except for an explicitly plain-http APP_ORIGIN — the
    # installer's localhost mode (SPEC §6.2). Which world this boot is in
    # comes from the env the test set.
    expected_ssl = !ENV["APP_ORIGIN"].to_s.start_with?("http://")
    raise "force_ssl should be \#{expected_ssl}" unless Rails.application.config.force_ssl == expected_ssl
    raise "assume_ssl should be \#{expected_ssl}" unless Rails.application.config.assume_ssl == expected_ssl
    # The env override the installer uses in tailscale mode (SPEC §6.1).
    expected_gate = ENV["DIABERRY_GATED_SETUP"] != "false"
    raise "gated_setup should be \#{expected_gate}" unless Diaberry.gated_setup == expected_gate
    puts "SINGLE_SECRET_BOOT_OK"
  RUBY

  test "production boots with only SECRET_KEY_BASE and encrypts with keys derived from it" do
    assert_boot_check
  end

  test "a plain-http localhost APP_ORIGIN turns SSL enforcement off, https keeps it on" do
    assert_boot_check("APP_ORIGIN" => "http://localhost:3000",
                      "DIABERRY_GATED_SETUP" => "false")
  end

  private

  def assert_boot_check(extra_env = {})
    Dir.mktmpdir("diaberry-boot") do |dir|
      copy_fresh_clone_into dir

      output = IO.popen(
        {
          "RAILS_ENV" => "production",
          "SECRET_KEY_BASE" => SecureRandom.hex(64),
          "RAILS_MASTER_KEY" => nil,
          "BUNDLE_GEMFILE" => File.join(dir, "Gemfile"),
          "SOLID_QUEUE_IN_PUMA" => nil,
          "APP_ORIGIN" => nil
        }.merge(extra_env),
        [ RbConfig.ruby, "bin/rails", "runner", CHECK ],
        chdir: dir, err: [ :child, :out ], &:read
      )

      assert_includes output, "SINGLE_SECRET_BOOT_OK",
                      "production did not boot as expected:\n#{output}"
    end
  end

  def copy_fresh_clone_into(dir)
    files = IO.popen(%w[git ls-files --cached --others --exclude-standard], chdir: Rails.root.to_s, &:read).split("\n")
    files.each do |file|
      source = Rails.root.join(file)
      next unless source.file?
      target = File.join(dir, file)
      FileUtils.mkdir_p(File.dirname(target))
      FileUtils.cp(source, target)
    end
  end
end
