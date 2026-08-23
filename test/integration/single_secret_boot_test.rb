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
    puts "SINGLE_SECRET_BOOT_OK"
  RUBY

  test "production boots with only SECRET_KEY_BASE and encrypts with keys derived from it" do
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
        },
        [ RbConfig.ruby, "bin/rails", "runner", CHECK ],
        chdir: dir, err: [ :child, :out ], &:read
      )

      assert_includes output, "SINGLE_SECRET_BOOT_OK",
                      "production did not boot from SECRET_KEY_BASE alone:\n#{output}"
    end
  end

  private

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
