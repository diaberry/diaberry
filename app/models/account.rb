# The single account, as a whole: the states it can be in and the one
# irreversible thing that can be done to it.
module Account
  class << self
    def exists? = User.exists?

    # An account with no passkey is not protecting anything: there is no
    # credential to bypass. It happens when the account was made outside the
    # wizard — `dev:seed_synthetic` does exactly that — and without a way to
    # claim it the app would be unreachable, since onboarding is gone the
    # moment a user row exists.
    #
    # It cannot happen through the app: onboarding creates the user and the
    # passkey in one transaction, and Profile refuses to remove the last one.
    def unclaimed? = User.exists? && Passkey.none?

    def claimed? = Passkey.exists?
  end
end
