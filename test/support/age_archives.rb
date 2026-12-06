require "open3"

# What the backup tests need to know about age (SPEC §13.3).
#
# The first lines of an age file, as age 1.4.0 wrote them, cut short: enough for
# `Backup::Key` to read, and for a test to need no age at all. And the real age,
# for the tests that run `bin/backup` and `bin/restore` for real: `age-keygen -pq`
# arrived in age 1.3, and a machine may have none, or Debian's 1.2.1. Those tests
# skip on such a machine, and say what to install. CI installs the version the
# image ships (`.github/workflows/ci.yml`, read from the Dockerfile).
module AgeArchives
  CLASSICAL = "age-encryption.org/v1\n-> X25519 apRXFOZbGO0Hd1NnLHs4DonKfOvMEk4omMotucNIZEE\n" \
              "uNmcxB7UNOZrpl8wMmlmfGhzgxbxhXvXkTTIwQbEOLg\n--- 5Zj8ab6rD7ZTvJSMtwtXvmoK5aEplPVRVwE0XW6D5wU\n".b.freeze

  # The share of a hybrid key is 1,500 characters long, so this line is longer
  # than `Backup::Key` reads; the type, at its head, is not.
  POST_QUANTUM = "age-encryption.org/v1\n-> mlkem768x25519 #{"lht6xlkvc4iN3BjBcQuCtyPFDq3p2CxgJY6G6Xoqli" * 35}\n".b.freeze

  MINIMUM = Gem::Version.new("1.3.0")

  # The age on PATH, as a Gem::Version, or nil when there is none.
  def self.version
    return @version if defined?(@version)

    out, status = Open3.capture2e("age", "--version")
    @version = status.success? ? Gem::Version.new(out[/\d+\.\d+\.\d+/]) : nil
  rescue SystemCallError, ArgumentError
    @version = nil
  end

  def self.post_quantum_capable? = !version.nil? && version >= MINIMUM

  LOCK_SKIP = "needs age #{MINIMUM} or newer with age-plugin-batchpass beside it on PATH (the image ships both; " \
              "a release tarball from github.com/FiloSottile/age has them)".freeze

  SKIP = "needs age #{MINIMUM} or newer on PATH for `age-keygen -pq` (the image ships the one in the " \
         "Dockerfile; on a Mac, `brew install age`)".freeze
end
