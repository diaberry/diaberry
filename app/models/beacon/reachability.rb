module Beacon
  # Whether a link minted here can be opened by anyone else (BEACON §8).
  #
  # The loop uploads from anywhere and the follower fetches from anywhere, so
  # sharing needs a public HTTPS address - or everyone on the same tailnet. An
  # install reachable only at `diaberry.localhost` can be followed from that
  # machine and nowhere else, and the sharing section says so in one sentence
  # rather than minting links that will never work.
  module Reachability
    TAILNET_SENTENCE = "Your Diaberry is private to your tailnet. People you share with need " \
                       "Tailscale too, or you need a public address. See the manual.".freeze

    class << self
      def public_address? = Diaberry.origin.start_with?("https://") && Diaberry.gated_setup

      def tailnet_sentence = TAILNET_SENTENCE
    end
  end
end
