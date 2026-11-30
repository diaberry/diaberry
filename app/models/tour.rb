# The onboarding tour: an optional walk through example screens that offers
# itself once, after the setup wizard, on a computer (SPEC §8.13).
#
# This is only the question of who is offered it. The one thing the tour keeps
# is `users.tour_finished_at`, set by the browser when the tour ends in any way
# — finished, "I already know how it works", or left halfway. Nothing else about
# it is ever saved.
module Tour
  class << self
    # Allowed to see the tour at all: signed in, past the setup screen (which is
    # where the first session ends, SPEC §8.1), and not on a phone. A tablet
    # and a narrow window are left to the stylesheet and the controller, which
    # can see a screen and a pointer; the server can only read a user agent
    # (§7.5), so it answers for the one device it can name.
    def available?(user:, user_agent:)
      user.present? && user.setup_finished_at.present? && !DeviceName.phone?(user_agent)
    end

    # The popup is drawn: available, and never ended. A person who is offered it
    # on a phone is offered it again on the next desktop visit, because the
    # phone never sets the flag.
    def offered?(user:, user_agent:)
      available?(user: user, user_agent: user_agent) && user.tour_finished_at.nil?
    end

    # What the card calls them. The first word of the name, or a word that still
    # reads as a greeting for an account that has none.
    def first_name(user)
      user&.name.to_s.split.first.presence || "there"
    end
  end
end
