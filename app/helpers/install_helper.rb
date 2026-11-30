# Who sees the "add Diaberry to your phone" prompt, and where (SPEC §7.5).
module InstallHelper
  # The point of both surfaces is to get the app onto a phone, so a phone
  # signing in ends them: every sign-in opens a `devices` row that records what
  # it was on, and a row named iPhone, iPad or Android phone is the app being
  # on a phone rather than a proxy for it (SPEC §3.2b, §6.1).
  #
  # This counted passkeys until a user asked the right question — "what if you
  # have iphone with the same passkey (cause you use icloud keychain)?" A synced
  # keychain makes that count wrong in both directions. Signing in on the phone
  # with the passkey iCloud already holds creates no second passkey at all
  # (`SessionsController` only stamps `last_used_at`), so the prompt would have
  # stayed for ever for most Apple users; and a second passkey enrolled on a
  # laptop ended a prompt about a phone the app had never been near. The
  # passkeys section says as much in its own copy — "Passkeys that sync may
  # already be on your other devices" — while this one line assumed otherwise.
  def install_prompt_wanted?
    Current.user.present? && Current.user.devices.pocket.none?
  end

  # The permanent section on the profile page. No X, no cadence: it is a way
  # in, not a nudge.
  def show_install_section? = install_prompt_wanted?

  # The floating banner. Not on the profile page, which already carries the
  # section — one page, one prompt.
  def show_install_banner?
    return false if controller_name == "profile"
    return false unless install_prompt_wanted?
    # One card in the corner at a time: the tour's popup is the newcomer's first
    # question, and this one gets its turn once that is answered (SPEC §8.13).
    return false if show_tour?

    Install::Banner.from_cookie(cookies.signed[:install_banner]).show?
  end

  def install_qr = Install::QrCode.for(request.base_url)
end
